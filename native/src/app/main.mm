#import <Foundation/Foundation.h>

#include <chrono>
#include <cstdio>

#include "core/clause_segmenter.hpp"
#include "speech/microphone.hpp"
#include "speech/transcriber.hpp"

int main(int argc, char** argv) {
    @autoreleasepool {
        zg::Transcriber t;
        auto now = [] { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); };
        double start = now();
        auto problem = t.load(argv[1]);
        if (!problem.empty()) { printf("%s\n", problem.c_str()); return 1; }
        printf("load %.2fs\n", now() - start);
        for (int a = 2; a < argc; ++a) {
            t.reset();
            zg::ClauseSegmenter s;
            auto audio = zg::readAudioFile(@(argv[a]));
            double busy = 0, worst = 0;
            auto print = [&](std::vector<zg::Clause> cs, double at) { for (auto& c : cs) printf("  %5.2fs [%s]\n", at, c.text.c_str()); };
            for (size_t i = 0; i < audio.size(); i += 640) {
                double b = now();
                t.feed(audio.data() + i, std::min<size_t>(640, audio.size() - i));
                double d = now() - b; busy += d; worst = std::max(worst, d);
                print(s.update(t.text(), t.silence()), (i + 640) / 16000.0);
            }
            t.finish();
            print(s.finish(t.text()), audio.size() / 16000.0);
            printf("%s\n  busy %.2f / %.2fs, worst step %.0fms\n", t.text().c_str(), busy, audio.size() / 16000.0, worst * 1000);
        }
    }
}
