#include "app/agent_process.hpp"

#include <csignal>

#include "app/paths.hpp"

namespace zg {

AgentProcess::AgentProcess(Handler handler)
    : handler_(std::move(handler)), writing_(dispatch_queue_create("zero-gravity.agent", DISPATCH_QUEUE_SERIAL)) {
    std::signal(SIGPIPE, SIG_IGN); // Writing to an agent that has just died must not take the app down with it.
}

AgentProcess::~AgentProcess() {
    quitting_ = true;
    [task_ terminate];
}

void AgentProcess::start() {
    task_ = [NSTask new];
    task_.executableURL = [NSURL fileURLWithPath:paths::node()];
    task_.arguments = @[ paths::agent() ];
    NSMutableDictionary* environment = [NSProcessInfo.processInfo.environment mutableCopy];
    environment[@"ZERO_GRAVITY_CLAUDE"] = paths::claude();
    task_.environment = environment;
    task_.currentDirectoryURL = [NSURL fileURLWithPath:NSTemporaryDirectory()];

    NSPipe* input = [NSPipe pipe];
    NSPipe* output = [NSPipe pipe];
    task_.standardInput = input;
    task_.standardOutput = output;
    [NSFileManager.defaultManager createFileAtPath:paths::log() contents:nil attributes:@{NSFilePosixPermissions : @0600}];
    task_.standardError = [NSFileHandle fileHandleForWritingAtPath:paths::log()] ?: NSFileHandle.fileHandleWithNullDevice;
    input_ = input.fileHandleForWriting;

    task_.terminationHandler = ^(NSTask*) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (quitting_) return;
            input_ = nil;
            if (restarts_++ < 5) start();
            else handler_(@{@"type" : @"problem", @"kind" : @"other", @"message" : @"Zero Gravity's agent keeps stopping. See Zero Gravity.log in ~/Library/Logs."});
        });
    };
    NSError* error = nil;
    if (![task_ launchAndReturnError:&error]) {
        handler_(@{@"type" : @"problem", @"kind" : @"other", @"message" : error.localizedDescription ?: @"The agent could not be started."});
        return;
    }
    read(output.fileHandleForReading);
}

void AgentProcess::read(NSFileHandle* output) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        NSMutableData* buffer = [NSMutableData data];
        while (true) {
            @autoreleasepool {
                NSData* chunk = output.availableData;
                if (!chunk.length) return;
                [buffer appendData:chunk];
                const char newline = '\n';
                NSData* separator = [NSData dataWithBytes:&newline length:1];
                for (NSRange found; (found = [buffer rangeOfData:separator options:0 range:NSMakeRange(0, buffer.length)]).length;) {
                    NSData* line = [buffer subdataWithRange:NSMakeRange(0, found.location)];
                    [buffer replaceBytesInRange:NSMakeRange(0, NSMaxRange(found)) withBytes:nullptr length:0];
                    NSDictionary* message = [NSJSONSerialization JSONObjectWithData:line options:0 error:nil];
                    if ([message isKindOfClass:NSDictionary.class]) dispatch_async(dispatch_get_main_queue(), ^{ handler_(message); });
                }
            }
        }
    });
}

void AgentProcess::send(NSDictionary* message) {
    NSFileHandle* input = input_;
    if (!input) return;
    NSMutableData* line = [[NSJSONSerialization dataWithJSONObject:message options:0 error:nil] mutableCopy];
    [line appendBytes:"\n" length:1];
    dispatch_async(writing_, ^{ [input writeData:line error:nil]; });
}

} // namespace zg
