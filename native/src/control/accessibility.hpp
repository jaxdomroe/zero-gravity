#pragma once

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

#include <functional>
#include <string>
#include <vector>

#include "control/target.hpp"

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

/// What the window being worked in shows.
struct Screen {
    std::string app, bundle, window, url;
    std::vector<Element> elements;
    std::vector<Element> landmarks; ///< Page sections such as the footer, even when scrolled out of view.
    size_t omitted = 0;
    bool loading = false;
    bool partial = false; ///< The app answered too slowly to read all of it.

    /// Compact text for the model, one element per line.
    std::string describe() const;
};

/// Reads other apps through macOS Accessibility: exact labels and positions rather than guesses from pixels.
/// Elements keep the same id for as long as they exist. Use from one thread.
class Accessibility {
  public:
    /// @param target decides which app is read.
    explicit Accessibility(Target& target);

    /// Lists what is visible in the target app.
    Screen read();

    /// The scroll area or page around a point, looked up once so that `scrollMark` stays cheap. nil if none.
    id scrollArea(CGPoint point);

    /// A few values that change when the content at a point scrolls, for a fraction of the cost of `read`.
    /// Empty when the app does not say.
    std::string scrollMark(CGPoint point, id area);

    /// Searches the whole window, including parts scrolled out of view.
    std::vector<Element> find(const std::string& query);

    /// All text inside an element, or in the whole document when `id` is 0.
    std::string text(int id);

    /// The underlying element, or nil if it is unknown or no longer exists.
    id element(int id) const;
    Element describe(int id);

    /// True while a page in the target window is still loading.
    bool loading();

    /// Asks an app to expose its contents. Browsers and Electron apps only do so on request, and Chrome then
    /// takes two seconds to comply.
    /// @return false if the app is not far enough along to be asked.
    static bool enable(pid_t pid);

    /// Does that ahead of time for every app that is running now or starts later. Main thread only.
    static void enableEverywhere();

    /// True for browsers and apps built on one, which stop updating their pages while nobody can see them.
    static bool pausesWhenCovered(pid_t pid);

  private:
    int identify(id element);
    Element make(id element, NSDictionary* attributes);
    id root();
    id webArea(id root) const;

    Target& target_;
    NSMapTable<id, NSNumber*>* ids_;
    NSMutableDictionary<NSNumber*, id>* elements_;
    int nextId_ = 1;
};

/// Reads one attribute, or nil.
id axValue(id element, NSString* attribute);
CGRect axFrame(id element);
bool axPerform(id element, NSString* action);
bool axSet(id element, NSString* attribute, id value);
std::string toString(id value);

} // namespace zg
