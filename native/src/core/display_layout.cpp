#include "core/display_layout.hpp"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <numeric>

namespace zg {
namespace {

constexpr size_t kMostApps = 6; ///< Enough to recognise a display by, without a long list.

double centreX(const Rect& r) { return (r.left + r.right) / 2; }
double centreY(const Rect& r) { return (r.top + r.bottom) / 2; }
double width(const Rect& r) { return r.right - r.left; }
double height(const Rect& r) { return r.bottom - r.top; }

/// True if two displays are side by side rather than one above the other.
bool sideBySide(const Rect& a, const Rect& b) {
    const double sharedWidth = std::min(a.right, b.right) - std::max(a.left, b.left);
    return sharedWidth < 0.5 * std::min(width(a), width(b));
}

std::string number(size_t index) { return std::to_string(index + 1); }

/// Where a display is compared with the main one, such as "left of display 2".
std::string place(const DisplayFacts& display, const DisplayFacts& main, size_t mainIndex) {
    const double dx = centreX(display.frame) - centreX(main.frame), dy = centreY(display.frame) - centreY(main.frame);
    const char* where = std::abs(dy) > std::abs(dx) ? (dy < 0 ? "above" : "below") : (dx < 0 ? "left of" : "right of");
    return std::string(where) + " display " + number(mainIndex);
}

} // namespace

void orderLeftToRight(std::vector<DisplayFacts>& displays) {
    std::stable_sort(displays.begin(), displays.end(), [](const DisplayFacts& a, const DisplayFacts& b) { return centreX(a.frame) < centreX(b.frame); });
    // Of two stacked displays the top one comes first. Each swap removes one pair that is upside down, so this ends.
    for (bool swapped = true; swapped;) {
        swapped = false;
        for (size_t i = 0; i + 1 < displays.size(); ++i)
            if (!sideBySide(displays[i].frame, displays[i + 1].frame) && centreY(displays[i + 1].frame) < centreY(displays[i].frame)) {
                std::swap(displays[i], displays[i + 1]);
                swapped = true;
            }
    }
}

std::string describeDisplays(const std::vector<DisplayFacts>& displays) {
    if (displays.empty()) return "No display was found.";
    const size_t count = displays.size();
    size_t mainIndex = 0;
    for (size_t i = 0; i < count; ++i)
        if (displays[i].main) mainIndex = i;

    std::string text = count == 1 ? "1 display:\n" : std::to_string(count) + " displays, numbered from left to right:\n";
    for (size_t i = 0; i < count; ++i) {
        const DisplayFacts& display = displays[i];
        char size[96];
        if (display.inches > 0)
            std::snprintf(size, sizeof size, "%.0f inches, %.0f×%.0f points", display.inches, width(display.frame), height(display.frame));
        else std::snprintf(size, sizeof size, "%.0f×%.0f points", width(display.frame), height(display.frame));

        text += number(i) + ". “" + display.name + "”: ";
        if (display.builtIn) text += "the Mac's own built-in screen, ";
        text += size;
        if (count > 1) text += display.main ? ", main display with the menu bar" : ", " + place(display, displays[mainIndex], mainIndex);
        text += ".";
        if (!display.user.empty()) text += " The user is here, in " + display.user + ".";
        if (!display.agent.empty()) text += " Your window is here, in " + display.agent + ".";
        std::vector<std::string> others;
        for (const std::string& app : display.apps)
            if (app != display.user && app != display.agent && others.size() < kMostApps) others.push_back(app);
        if (!others.empty()) {
            text += display.user.empty() && display.agent.empty() ? " Showing: " : " Also showing: ";
            for (size_t j = 0; j < others.size(); ++j) text += (j ? ", " : "") + others[j];
            text += ".";
        } else if (display.user.empty() && display.agent.empty()) {
            text += " Nothing open on it.";
        }
        text += "\n";
    }
    if (count > 1) {
        const bool physical = std::all_of(displays.begin(), displays.end(), [](const DisplayFacts& d) { return d.inches > 0; });
        std::vector<size_t> order(count);
        std::iota(order.begin(), order.end(), 0);
        std::stable_sort(order.begin(), order.end(), [&](size_t a, size_t b) {
            if (physical) return displays[a].inches > displays[b].inches;
            return width(displays[a].frame) * height(displays[a].frame) > width(displays[b].frame) * height(displays[b].frame);
        });
        text += physical ? "Largest first, by screen size: " : "Largest first, by space for windows: ";
        for (size_t j = 0; j < count; ++j) text += (j ? ", " : "") + number(order[j]);
        text += ".\n";
    }
    return text;
}

} // namespace zg
