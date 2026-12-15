#include "speech/mel_features.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <numbers>

namespace zg {
namespace {

// Slaney's mel scale: linear below 1 kHz, logarithmic above.
constexpr float kLinearStep = 200.0f / 3.0f;
constexpr float kBreakHz = 1000.0f;
constexpr float kBreakMel = kBreakHz / kLinearStep;
const float kLogStep = std::log(6.4f) / 27.0f;

float hzToMel(float hz) { return hz >= kBreakHz ? kBreakMel + std::log(hz / kBreakHz) / kLogStep : hz / kLinearStep; }
float melToHz(float mel) {
    return mel >= kBreakMel ? kBreakHz * std::exp(kLogStep * (mel - kBreakMel)) : kLinearStep * mel;
}

constexpr float kPreemphasis = 0.97f;
const float kLogGuard = std::ldexp(1.0f, -24);

} // namespace

MelFeatures::MelFeatures(int windowSamples)
    : windowSamples_(windowSamples), frames_(windowSamples / kHop + 1),
      fft_(vDSP_DFT_zop_CreateSetup(nullptr, kFft, vDSP_DFT_FORWARD)), hann_(kWindow), filters_(kBands * kBins),
      padded_(windowSamples + kFft), power_(static_cast<size_t>(frames_) * kBins) {
    for (int i = 0; i < kWindow; ++i)
        hann_[i] = 0.5f * (1.0f - std::cos(2.0f * std::numbers::pi_v<float> * i / (kWindow - 1)));

    std::array<float, kBands + 2> edges;
    const float top = hzToMel(8000.0f);
    for (int i = 0; i < kBands + 2; ++i) edges[i] = melToHz(top * i / (kBands + 1));
    for (int band = 0; band < kBands; ++band) {
        const float left = edges[band], centre = edges[band + 1], right = edges[band + 2];
        const float norm = 2.0f / (right - left);
        for (int bin = 0; bin < kBins; ++bin) {
            const float hz = bin * 16000.0f / kFft;
            float& weight = filters_[band * kBins + bin];
            if (hz >= left && hz < centre) weight = norm * (hz - left) / (centre - left);
            else if (hz >= centre && hz <= right) weight = norm * (right - hz) / (right - centre);
        }
    }
}

MelFeatures::~MelFeatures() { vDSP_DFT_DestroySetup(fft_); }

int MelFeatures::compute(const float* audio, int valid, float* output) {
    // Pre-emphasis into a buffer padded by half an FFT on both sides.
    float* body = padded_.data() + kFft / 2;
    const float negative = -kPreemphasis;
    body[0] = audio[0];
    vDSP_vsma(audio, 1, &negative, audio + 1, 1, body + 1, 1, windowSamples_ - 1);

    std::array<float, kFft> real{}, imaginary{}, realOut, imaginaryOut;
    constexpr int kOffset = (kFft - kWindow) / 2;
    for (int frame = 0; frame < frames_; ++frame) {
        vDSP_vmul(padded_.data() + frame * kHop + kOffset, 1, hann_.data(), 1, real.data() + kOffset, 1, kWindow);
        vDSP_DFT_Execute(fft_, real.data(), imaginary.data(), realOut.data(), imaginaryOut.data());
        // One column per frame, so the filterbank can be applied in a single matrix multiply.
        for (int bin = 0; bin < kBins; ++bin)
            power_[static_cast<size_t>(bin) * frames_ + frame] =
                realOut[bin] * realOut[bin] + imaginaryOut[bin] * imaginaryOut[bin];
    }
    vDSP_mmul(filters_.data(), 1, power_.data(), 1, output, 1, kBands, frames_, kBins);

    // NeMo counts one frame fewer than it computes, and normalises over the counted ones only.
    const int validFrames = std::min(valid / kHop, frames_);
    for (int band = 0; band < kBands; ++band) {
        float* row = output + static_cast<size_t>(band) * frames_;
        for (int i = 0; i < validFrames; ++i) row[i] = std::log(row[i] + kLogGuard);
        float mean = 0;
        for (int i = 0; i < validFrames; ++i) mean += row[i];
        mean /= std::max(validFrames, 1);
        float variance = 0;
        for (int i = 0; i < validFrames; ++i) variance += (row[i] - mean) * (row[i] - mean);
        const float deviation = std::sqrt(variance / std::max(validFrames - 1, 1)) + 1e-5f;
        for (int i = 0; i < validFrames; ++i) row[i] = (row[i] - mean) / deviation;
        std::fill(row + validFrames, row + frames_, 0.0f);
    }
    return validFrames;
}

} // namespace zg
