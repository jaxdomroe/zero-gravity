#pragma once

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

#include <functional>
#include <string>
#include <vector>

namespace zg {

/// Something on screen that can be read or acted on.
struct Element {
    int id = 0;
    std::string role;  ///< "button", "link", "field", "text", ...
    std::string label;
    std::string value;
    CGRect frame{};
    bool focused = false;
    bool disabled = false;
    bool offscreen = false;
    bool interactive = false;
};

/// What the user is looking at.
struct Screen {
    std::string app, bundle, window, url;
    std::vector<Element> elements;
    std::vector<Element> landmarks; ///< Page sections such as the footer, even when scrolled out of view.
    size_t omitted = 0;
    bool loading = false;

    /// Compact text for the model, one element per line.
    std::string describe() const;
};

/// Reads other apps through macOS Accessibility: exact labels and positions rather than guesses from pixels.
/// Elements keep the same id for as long as they exist. Use from one thread.
class Accessibility {
  public:
    Accessibility();

    /// Lists what is visible in the frontmost app.
    Screen read();

    /// Searches the whole window, including parts scrolled out of view.
    std::vector<Element> find(const std::string& query);

    /// All text inside an element, or in the whole document when `id` is 0.
    std::string text(int id);

    /// Selects an element's text the way dragging across it would. Web pages only.
    bool select(int id);

    /// The underlying element, or nil if it is unknown or no longer exists.
    id element(int id) const;
    Element describe(int id);

    /// True while a page in the frontmost window is still loading.
    bool loading();

    /// Asks an app to expose its contents. Browsers and Electron apps only do so on request, and Chrome then
    /// takes two seconds to comply.
    /// @return false if the app is not far enough along to be asked.
    static bool enable(pid_t pid);

    /// Does that ahead of time for every app that is running now or starts later. Main thread only.
    static void enableEverywhere();

  private:
    int identify(id element);
    Element make(id element, NSDictionary* attributes);
    id root(pid_t* pid) const;
    id webArea(id root) const;

    NSMapTable<id, NSNumber*>* ids_;
    NSMutableDictionary<NSNumber*, id>* elements_;
    int nextId_ = 1;
};

/// The app the user is in. Safe to call from any thread.
NSRunningApplication* frontmostApp();

/// Reads one attribute, or nil.
id axValue(id element, NSString* attribute);
CGRect axFrame(id element);
bool axPerform(id element, NSString* action);
bool axSet(id element, NSString* attribute, id value);
std::string toString(id value);

} // namespace zg
