#pragma once

#import <Foundation/Foundation.h>

#include <functional>

namespace zg {

/// Runs the agent as a child process and exchanges lines of JSON with it. See agent/src/protocol.ts.
/// Use from the main thread.
class AgentProcess {
  public:
    using Handler = std::function<void(NSDictionary* message)>;

    /// @param handler called on the main thread.
    explicit AgentProcess(Handler handler);
    ~AgentProcess();

    void start();
    void send(NSDictionary* message);

  private:
    void read(NSFileHandle* output);

    Handler handler_;
    NSTask* task_;
    NSFileHandle* input_;
    dispatch_queue_t writing_;
    int restarts_ = 0;
    bool quitting_ = false;
};

} // namespace zg
