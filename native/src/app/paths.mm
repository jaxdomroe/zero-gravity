#include "app/paths.hpp"

namespace zg::paths {
namespace {

NSString* resolve(const char* variable, NSString* bundled) {
    if (const char* value = getenv(variable)) return @(value);
    return [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:bundled];
}

} // namespace

NSString* node() { return resolve("ZERO_GRAVITY_NODE", @"Contents/Helpers/node"); }
NSString* agent() { return resolve("ZERO_GRAVITY_AGENT", @"Contents/Resources/agent.mjs"); }
NSString* claude() { return resolve("ZERO_GRAVITY_CLAUDE", @"Contents/Helpers/claude"); }

NSString* support() { return [@"~/Library/Application Support/Zero Gravity" stringByExpandingTildeInPath]; }

NSString* speechModel() {
    if (const char* value = getenv("ZERO_GRAVITY_MODEL")) return @(value);
    return [support() stringByAppendingPathComponent:@"Models/parakeet-unified-en-0.6b"];
}

NSString* log() { return [@"~/Library/Logs/Zero Gravity.log" stringByExpandingTildeInPath]; }

} // namespace zg::paths
