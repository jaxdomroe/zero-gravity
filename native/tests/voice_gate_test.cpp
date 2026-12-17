#include "core/voice_gate.hpp"

#include <cmath>

#include "test.hpp"

namespace {

/// @return how many samples came through.
size_t feedTone(zg::VoiceGate& gate, double seconds, float amplitude) {
    size_t passed = 0;
    for (int block = 0; block < static_cast<int>(std::lround(seconds * 25)); ++block) {
        std::vector<float> samples(640);
        for (size_t i = 0; i < samples.size(); ++i) samples[i] = amplitude * std::sin(static_cast<float>(i) * 0.3f);
        passed += gate.feed(std::move(samples)).size();
    }
    return passed;
}

} // namespace

TEST(nothing_is_transcribed_while_it_is_quiet) {
    zg::VoiceGate gate(16000);
    feedTone(gate, 2, 0.0005f);
    CHECK(!gate.open());
    CHECK(feedTone(gate, 60, 0.0005f) == 0);
}

TEST(a_voice_opens_the_gate_with_what_came_just_before) {
    zg::VoiceGate gate(16000);
    feedTone(gate, 5, 0);
    CHECK(feedTone(gate, 0.04, 0.1f) == 8000 + 640);
    CHECK(feedTone(gate, 1, 0.1f) == 16000);
    CHECK(feedTone(gate, 0.6, 0) == 9600); // A pause between two words.
    CHECK(gate.open());
    feedTone(gate, 1, 0);
    CHECK(!gate.open());
}

TEST(a_fan_does_not_keep_the_gate_open) {
    zg::VoiceGate gate(16000);
    feedTone(gate, 8, 0.01f);
    CHECK(!gate.open());
    feedTone(gate, 0.2, 0.05f);
    CHECK(gate.open());
}
