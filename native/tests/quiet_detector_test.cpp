#include "core/quiet_detector.hpp"

#include <cmath>
#include <vector>

#include "test.hpp"

namespace {

void feedTone(zg::QuietDetector& detector, double seconds, float amplitude) {
    std::vector<float> samples(static_cast<size_t>(seconds * 16000));
    for (size_t i = 0; i < samples.size(); ++i) samples[i] = amplitude * std::sin(static_cast<float>(i) * 0.3f);
    detector.feed(samples.data(), samples.size());
}

} // namespace

TEST(quiet_starts_when_the_voice_stops) {
    zg::QuietDetector detector(16000);
    feedTone(detector, 1, 0.1f);
    CHECK(detector.quiet() == 0);
    feedTone(detector, 0.5, 0);
    CHECK(std::abs(detector.quiet() - 0.5) < 0.03);
    feedTone(detector, 0.1, 0.1f);
    CHECK(detector.quiet() == 0);
}

TEST(steady_background_noise_counts_as_quiet) {
    zg::QuietDetector detector(16000);
    feedTone(detector, 6, 0.01f);
    CHECK(detector.quiet() > 1);
    feedTone(detector, 0.5, 0.2f);
    CHECK(detector.quiet() == 0);
    feedTone(detector, 0.5, 0.01f);
    CHECK(detector.quiet() > 0.4);
}
