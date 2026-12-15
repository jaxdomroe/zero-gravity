#pragma once

#include <Accelerate/Accelerate.h>

#include <vector>

namespace zg {

/// Log-mel features exactly as Parakeet was trained on them (NVIDIA NeMo's AudioToMelSpectrogramPreprocessor:
/// 16 kHz, 25 ms symmetric Hann window, 10 ms hop, 512-point FFT, 128 Slaney mel bands, per-band
/// normalisation).
class MelFeatures {
  public:
    static constexpr int kBands = 128;
    static constexpr int kHop = 160;

    explicit MelFeatures(int windowSamples);
    ~MelFeatures();
    MelFeatures(const MelFeatures&) = delete;
    MelFeatures& operator=(const MelFeatures&) = delete;

    /// Frames written by `compute`.
    int frames() const { return frames_; }

    /// @param audio  `windowSamples` samples, of which the first `valid` are real and the rest are zero.
    /// @param output `kBands * frames()` values, one row per band.
    /// @return       the number of valid frames.
    int compute(const float* audio, int valid, float* output);

  private:
    static constexpr int kFft = 512;
    static constexpr int kWindow = 400;
    static constexpr int kBins = kFft / 2 + 1;

    const int windowSamples_;
    const int frames_;
    vDSP_DFT_Setup fft_;
    std::vector<float> hann_, filters_, padded_, power_;
};

} // namespace zg
