// A streaming RNN-T decoder for the Core ML conversion of Parakeet Unified published by FluidInference.
// The windowing scheme follows FluidAudio's StreamingUnifiedAsrManager (Apache 2.0), see NOTICE.

#include "speech/transcriber.hpp"

#import <CoreML/CoreML.h>

#include <algorithm>
#include <vector>

#include "core/quiet_detector.hpp"
#include "speech/mel_features.hpp"

namespace zg {
namespace {

// The encoder looks at [left | chunk | right] frames of 80 ms and produces text for the chunk.
constexpr int kFrame = 1280;
constexpr int kLeft = 70, kChunk = 2, kRight = 2;
constexpr int kWindow = (kLeft + kChunk + kRight) * kFrame;
constexpr int kBlank = 1024;
constexpr int kMaxSymbolsPerFrame = 10;
constexpr int kEncoderWidth = 1024;

NSString* const kEncoderFile = @"parakeet_unified_encoder_streaming_70_2_2_int8.mlmodelc";
NSString* const kDecoderFile = @"parakeet_unified_decoder.mlmodelc";
NSString* const kJointFile = @"parakeet_unified_joint_decision_single_step.mlmodelc";

MLMultiArray* makeArray(NSArray<NSNumber*>* shape, MLMultiArrayDataType type) {
    MLMultiArray* array = [[MLMultiArray alloc] initWithShape:shape dataType:type error:nil];
    [array getMutableBytesWithHandler:^(void* bytes, NSInteger size, NSArray<NSNumber*>*) { memset(bytes, 0, size); }];
    return array;
}

id<MLFeatureProvider> features(NSDictionary<NSString*, MLMultiArray*>* arrays) {
    return [[MLDictionaryFeatureProvider alloc] initWithDictionary:arrays error:nil];
}

} // namespace

struct Transcriber::Impl {
    MLModel *encoder, *decoder, *joint;
    std::vector<std::string> vocabulary;
    MelFeatures mel{kWindow};
    QuietDetector quiet{kSampleRate};

    // Audio. `audio[0]` is sample number `audioStart` of the stream.
    std::vector<float> audio;
    size_t audioStart = 0;
    size_t consumed = 0;
    size_t decodedFrames = 0;
    size_t lastWordFrame = 0;

    // Reusable model inputs.
    std::vector<float> window = std::vector<float>(kWindow);
    MLMultiArray* melInput = makeArray(@[ @1, @(MelFeatures::kBands), @(kWindow / MelFeatures::kHop + 1) ],
                                       MLMultiArrayDataTypeFloat32);
    MLMultiArray* melLength = makeArray(@[ @1 ], MLMultiArrayDataTypeInt32);
    MLMultiArray* encoderStep = makeArray(@[ @1, @(kEncoderWidth), @1 ], MLMultiArrayDataTypeFloat32);

    // Prediction network: its output for the last token, and the state that comes after it.
    MLMultiArray *prediction, *hidden, *cell;

    std::string text;

    size_t received() const { return audioStart + audio.size(); }

    void predict(int token) {
        MLMultiArray* target = makeArray(@[ @1, @1 ], MLMultiArrayDataTypeInt32);
        target[0] = @(token);
        MLMultiArray* length = makeArray(@[ @1 ], MLMultiArrayDataTypeInt32);
        length[0] = @1;
        auto output = [decoder
            predictionFromFeatures:features(@{@"targets" : target, @"target_length" : length, @"h_in" : hidden, @"c_in" : cell})
                             error:nil];
        if (!output) return;
        prediction = [output featureValueForName:@"decoder"].multiArrayValue;
        hidden = [output featureValueForName:@"h_out"].multiArrayValue;
        cell = [output featureValueForName:@"c_out"].multiArrayValue;
    }

    void reset() {
        audio.clear();
        audioStart = consumed = decodedFrames = lastWordFrame = 0;
        text.clear();
        quiet.reset();
        hidden = makeArray(@[ @2, @1, @640 ], MLMultiArrayDataTypeFloat32);
        cell = makeArray(@[ @2, @1, @640 ], MLMultiArrayDataTypeFloat32);
        predict(kBlank);
    }

    /// Transcribes the audio up to `end`, leaving the last `heldBack` frames for the next round.
    void transcribe(size_t end, int heldBack) {
        consumed = end;
        size_t begin = end > kWindow ? end - kWindow : 0;
        begin = (begin + kFrame - 1) / kFrame * kFrame;
        const size_t valid = end - begin;
        std::copy_n(audio.begin() + (begin - audioStart), valid, window.begin());
        std::fill(window.begin() + valid, window.end(), 0.0f);

        melLength[0] = @(mel.compute(window.data(), static_cast<int>(valid), static_cast<float*>(melInput.dataPointer)));
        auto output = [encoder predictionFromFeatures:features(@{@"mel" : melInput, @"mel_length" : melLength}) error:nil];
        MLMultiArray* encoded = [output featureValueForName:@"encoder"].multiArrayValue;
        if (!encoded) return;

        const size_t firstFrame = begin / kFrame;
        const int length = std::min([output featureValueForName:@"encoder_length"].multiArrayValue[0].intValue,
                                    encoded.shape[2].intValue);
        const int from = static_cast<int>(decodedFrames - firstFrame);
        for (int frame = from; frame < length - heldBack; ++frame) decode(encoded, frame, firstFrame + frame);
        decodedFrames = std::max(decodedFrames, firstFrame + std::max(length - heldBack, 0));

        // Keep only the audio that a later window can still reach.
        const size_t keep = end > kWindow ? end - kWindow : 0;
        if (keep > audioStart) {
            audio.erase(audio.begin(), audio.begin() + (keep - audioStart));
            audioStart = keep;
        }
    }

    void decode(MLMultiArray* encoded, int frame, size_t globalFrame) {
        const auto* source = static_cast<const float*>(encoded.dataPointer);
        auto* target = static_cast<float*>(encoderStep.dataPointer);
        const NSInteger featureStride = encoded.strides[1].integerValue, frameStride = encoded.strides[2].integerValue;
        for (int i = 0; i < kEncoderWidth; ++i) target[i] = source[i * featureStride + frame * frameStride];

        for (int symbol = 0; symbol < kMaxSymbolsPerFrame; ++symbol) {
            auto output = [joint
                predictionFromFeatures:features(@{@"encoder_step" : encoderStep, @"decoder_step" : prediction})
                                 error:nil];
            MLMultiArray* best = [output featureValueForName:@"token_id"].multiArrayValue;
            const int token = best ? best[0].intValue : kBlank;
            if (token == kBlank) return;
            if (token >= 0 && token < static_cast<int>(vocabulary.size())) text += vocabulary[token];
            lastWordFrame = globalFrame;
            predict(token);
        }
    }
};

Transcriber::Transcriber() : impl_(std::make_unique<Impl>()) {}
Transcriber::~Transcriber() = default;

std::string Transcriber::load(const std::string& modelDirectory) {
    @autoreleasepool {
        NSURL* directory = [NSURL fileURLWithPath:@(modelDirectory.c_str()) isDirectory:YES];
        std::string problem;
        auto loadModel = [&](NSString* file, MLComputeUnits units) -> MLModel* {
            MLModelConfiguration* configuration = [MLModelConfiguration new];
            configuration.computeUnits = units;
            NSError* error = nil;
            MLModel* model = [MLModel modelWithContentsOfURL:[directory URLByAppendingPathComponent:file]
                                               configuration:configuration
                                                       error:&error];
            if (!model) problem = error.localizedDescription.UTF8String;
            return model;
        };
        impl_->encoder = loadModel(kEncoderFile, MLComputeUnitsCPUAndNeuralEngine);
        impl_->decoder = loadModel(kDecoderFile, MLComputeUnitsCPUOnly); // Tiny, and faster without a round trip.
        impl_->joint = loadModel(kJointFile, MLComputeUnitsCPUOnly);
        if (!problem.empty()) return problem;

        NSData* data = [NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:@"vocab.json"]];
        NSDictionary<NSString*, NSString*>* vocabulary =
            data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (vocabulary.count != kBlank) return "The speech model's vocabulary is missing or damaged.";
        impl_->vocabulary.resize(vocabulary.count);
        for (NSString* index in vocabulary)
            impl_->vocabulary[static_cast<size_t>(index.integerValue) % kBlank] =
                [vocabulary[index] stringByReplacingOccurrencesOfString:@"▁" withString:@" "].UTF8String;
        reset();
        return {};
    }
}

void Transcriber::feed(const float* samples, size_t count) {
    @autoreleasepool {
        impl_->quiet.feed(samples, count);
        impl_->audio.insert(impl_->audio.end(), samples, samples + count);
        while (true) {
            const size_t needed = (impl_->consumed == 0 ? kChunk + kRight : kChunk) * kFrame;
            if (impl_->consumed + needed > impl_->received()) return;
            impl_->transcribe(impl_->consumed + needed, kRight);
        }
    }
}

void Transcriber::finish() {
    @autoreleasepool {
        if (impl_->received() > 0) impl_->transcribe(impl_->received(), 0);
    }
}

void Transcriber::reset() {
    @autoreleasepool { impl_->reset(); }
}

void Transcriber::shortenText(size_t length) {
    std::string& text = impl_->text;
    if (text.size() > length) text.erase(0, text.size() - length);
}

const std::string& Transcriber::text() const { return impl_->text; }

double Transcriber::silence() const {
    const double now = static_cast<double>(impl_->received()) / kSampleRate;
    const double sinceWord = now - static_cast<double>(impl_->lastWordFrame * kFrame) / kSampleRate;
    // Both must agree, because long words leave gaps between syllables. In a room too noisy to ever be quiet,
    // a longer gap between words has to do.
    constexpr double kNoisyRoomDelay = 1.0;
    return std::max(std::min(sinceWord, impl_->quiet.quiet()), sinceWord - kNoisyRoomDelay);
}

float Transcriber::level() const { return impl_->quiet.level(); }

} // namespace zg
