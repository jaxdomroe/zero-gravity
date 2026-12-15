#include "speech/microphone.hpp"

namespace zg {
namespace {

AVAudioFormat* speechFormat() {
    return [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:16000 channels:1 interleaved:NO];
}

std::vector<float> convert(AVAudioConverter* converter, AVAudioPCMBuffer* input) {
    const double ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate;
    AVAudioPCMBuffer* output =
        [[AVAudioPCMBuffer alloc] initWithPCMFormat:converter.outputFormat
                                      frameCapacity:static_cast<AVAudioFrameCount>(input.frameLength * ratio) + 64];
    __block bool supplied = false;
    [converter convertToBuffer:output
                         error:nil
            withInputFromBlock:^AVAudioBuffer*(AVAudioPacketCount, AVAudioConverterInputStatus* status) {
                // "No data now" rather than "end of stream" keeps the resampler's state for the next buffer.
                *status = supplied ? AVAudioConverterInputStatus_NoDataNow : AVAudioConverterInputStatus_HaveData;
                if (supplied) return nil;
                supplied = true;
                return input;
            }];
    const float* samples = output.floatChannelData[0];
    return {samples, samples + output.frameLength};
}

} // namespace

struct Microphone::Impl {
    Handler handler;
    AVAudioEngine* engine;
    id observer;
    bool running = false;

    NSString* open() {
        engine = [AVAudioEngine new];
        AVAudioInputNode* input = engine.inputNode;
        AVAudioFormat* format = [input outputFormatForBus:0];
        if (format.sampleRate == 0 || format.channelCount == 0) return @"No microphone was found.";
        AVAudioConverter* converter = [[AVAudioConverter alloc] initFromFormat:format toFormat:speechFormat()];
        if (!converter) return @"This microphone's audio format is not supported.";
        converter.channelMap = @[ @0 ];
        [input installTapOnBus:0
                    bufferSize:static_cast<AVAudioFrameCount>(format.sampleRate * 0.04)
                        format:format
                         block:^(AVAudioPCMBuffer* buffer, AVAudioTime*) { handler(convert(converter, buffer)); }];
        NSError* error = nil;
        if (![engine startAndReturnError:&error]) return error.localizedDescription;
        return nil;
    }

    void close() {
        [engine.inputNode removeTapOnBus:0];
        [engine stop];
        engine = nil;
    }
};

Microphone::Microphone(Handler handler) : impl_(std::make_unique<Impl>()) {
    impl_->handler = std::move(handler);
    Impl* impl = impl_.get();
    // Headphones plugged in, microphone switched: reopen with the new device.
    impl->observer = [NSNotificationCenter.defaultCenter
        addObserverForName:AVAudioEngineConfigurationChangeNotification
                    object:nil
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification* note) {
                    if (!impl->running || note.object != impl->engine) return;
                    impl->close();
                    impl->open();
                }];
}

Microphone::~Microphone() {
    [NSNotificationCenter.defaultCenter removeObserver:impl_->observer];
    stop();
}

NSString* Microphone::start() {
    if (impl_->running) return nil;
    NSString* problem = impl_->open();
    if (problem) impl_->close();
    impl_->running = !problem;
    return problem;
}

void Microphone::stop() {
    if (!impl_->running) return;
    impl_->running = false;
    impl_->close();
}

std::vector<float> readAudioFile(NSString* path) {
    AVAudioFile* file = [[AVAudioFile alloc] initForReading:[NSURL fileURLWithPath:path] error:nil];
    if (!file || file.length == 0) return {};
    AVAudioPCMBuffer* buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat
                                                             frameCapacity:static_cast<AVAudioFrameCount>(file.length)];
    if (![file readIntoBuffer:buffer error:nil]) return {};
    return convert([[AVAudioConverter alloc] initFromFormat:file.processingFormat toFormat:speechFormat()], buffer);
}

} // namespace zg
