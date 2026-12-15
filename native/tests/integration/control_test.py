#!/usr/bin/env python3
"""Drives a real browser window through the native engine and checks that the page really changed.

Another window, as large as the display, plays the part of the user's own work. The browser has to come into view
beside it, while that window keeps the keyboard and the pointer does not move.

Run it from a terminal that has the Accessibility and Screen Recording permissions, and keep your hands off
the keyboard and mouse while it runs:

    make -C native integration

It uses Google Chrome with a temporary profile, so your own browser data is never touched.
"""

import base64
import json
import pathlib
import re
import subprocess
import sys
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parents[3]
ENGINE = ROOT / "build/native/ZeroGravity"
BYSTANDER = ROOT / "build/native/tests/bystander"
PAGE = (ROOT / "native/tests/fixtures/page.html").as_uri()
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"


class Engine:
    def __init__(self):
        self.process = subprocess.Popen(
            [ENGINE, "--commands"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True
        )
        self.screen = ""
        self.slowest = {}

    def __call__(self, method, **parameters):
        started = time.time()
        self.process.stdin.write(f"{method} {json.dumps(parameters)}\n")
        self.process.stdin.flush()
        result = json.loads(self.process.stdout.readline())
        self.slowest[method] = max(self.slowest.get(method, 0), time.time() - started)
        self.screen = result.get("screen", self.screen)
        return result

    def id(self, pattern):
        match = re.search(rf"\[(\d+)\] {pattern}", self.screen)
        assert match, f"{pattern!r} is not on screen:\n{self.screen}"
        return int(match.group(1))


class Bystander:
    """The app the user is in."""

    def __init__(self):
        self.process = subprocess.Popen([BYSTANDER], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.process.stdout.readline()

    def __call__(self, command):
        self.process.stdin.write(command + "\n")
        self.process.stdin.flush()
        return json.loads(self.process.stdout.readline())


failures = 0


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"\n      {detail}"))


def clipboard():
    return subprocess.run(["pbpaste"], capture_output=True, text=True).stdout


def main():
    profile = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
    chrome = subprocess.Popen(
        [CHROME, f"--user-data-dir={profile.name}", "--no-first-run", "--no-default-browser-check",
         "--use-mock-keychain", "--window-size=1100,800", "--window-position=120,60", PAGE],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    saved = clipboard()
    engine = Engine()
    user = None
    try:
        time.sleep(3)
        front = f'tell application "System Events" to set frontmost of (first process whose unix id is {chrome.pid}) to true'
        subprocess.run(["osascript", "-e", front], check=True)
        time.sleep(0.5)
        engine("begin")
        user = Bystander()
        start = user("state")
        check("the user's window is in front", start["active"], start)
        engine("screen")
        check("reads the page", 'button "Press me"' in engine.screen and "footer (off screen)" in engine.screen, engine.screen)

        engine("click", id=engine.id('button "Press me"'))
        check("clicks a button", "Pressed at 0" in engine.screen, engine.screen)

        engine("click", id=engine.id('checkbox "I agree"'))
        check("ticks a checkbox", 'checkbox "I agree" = "on"' in engine.screen, engine.screen)

        result = engine("click", id=engine.id('button "Not available"'))
        check("refuses a disabled button", not result["ok"] and "disabled" in result["error"], result)

        engine("type_begin", into=engine.id('field "Email"'))
        for part in ("ada", "@exam", "ple.com"):
            engine("type_add", text=part)
        engine("type_end")
        check("types into a field", 'field "Email" = "ada@example.com"' in engine.screen, engine.screen)

        engine("type_begin", into=engine.id('field "Email"'), replace=True)
        engine("type_add", text="grace@example.com")
        engine("type_end")
        check("replaces a field", 'field "Email" = "grace@example.com"' in engine.screen, engine.screen)

        result = engine("type_begin", into=engine.id("password field"))
        check("refuses password fields", not result["ok"] and "password" in result["error"], result)

        text = "Voilà — 4 × 2 = 8 👩‍🚀 “done”.\nSecond line, with more words to type so that it has to flow."
        engine("type_begin", into=engine.id('text area "Notes"'))
        user("type The user keeps typing at the same time.")
        for i in range(0, len(text), 4):
            engine("type_add", text=text[i:i + 4])
        engine("type_end")
        typed = engine("read_text", id=engine.id('text area "Notes"'))["text"]
        check("streams unicode and line breaks", typed.strip() == text, repr(typed))

        time.sleep(0.5)
        state = user("state")
        check("the user can type at the same time", state["text"] == "The user keeps typing at the same time.", state)

        engine("scroll", direction="down", amount="page")
        check("scrolls", "Second paragraph." in engine.screen and "Press me" not in engine.screen, engine.screen)

        copied = engine("copy", id=engine.id("footer"))
        check("copies the footer", "Zero Gravity Inc." in clipboard() and "All rights reserved." in clipboard(), (copied, clipboard()))

        engine("scroll", direction="up", amount="end")
        check("scrolls to the top", 'button "Press me"' in engine.screen, engine.screen)
        engine("scroll", direction="down", amount="end")
        check("scrolls to the end", 'link "Contact"' in engine.screen, engine.screen)

        button = engine("find", query="press me")["matches"]
        engine("click", id=int(re.match(r"\[(\d+)\]", button).group(1)))
        engine("scroll", direction="up", amount="end")
        check("clicks something scrolled out of view", "Pressed at" in engine.screen, engine.screen)

        engine("click", id=engine.id('link "Second page"'))
        check("follows a link and waits", "?page=two" in engine.screen and 'heading "Second page"' in engine.screen, engine.screen)

        engine("press", keys="cmd+[")
        time.sleep(0.3)
        engine("screen")
        check("presses shortcuts", 'heading "Test page"' in engine.screen, engine.screen)
        check("rejects unknown keys", not engine("press", keys="cmd+banana")["ok"])

        engine("click", id=engine.id('text area "Notes"'))
        engine("type_begin")
        engine("type_add", text="copy me")
        engine("type_end")
        engine("press", keys="cmd+a")
        engine("press", keys="cmd+c")
        time.sleep(0.2)
        check("copies a selection with a shortcut", clipboard().endswith("copy me"), clipboard())
        engine("press", keys="delete")
        check("shortcuts reach the focused field", re.search(r'text area "Notes"(?! =)', engine.screen), engine.screen)

        shot = engine("screenshot")
        check("takes a screenshot", shot["ok"] and shot["width"] > 600, shot.get("error"))
        (ROOT / "build/window.jpg").write_bytes(base64.b64decode(shot.get("image", "")))
        box = engine("find", query="press me")["matches"]
        x, y = engine("frame", id=int(re.match(r"\[(\d+)\]", box).group(1)))["point"]
        engine("click", x=x, y=y)
        check("clicks by screenshot position", "Pressed at" in engine.screen, engine.screen)
        check("opens a menu item", engine("menu", path="View > Zoom In")["ok"])
        missing = engine("menu", path="View > Make Coffee")
        check("explains a missing menu item", "There is no menu item" in missing.get("error", ""), missing)
        check("explains a missing app", "No installed app" in engine("open_app", name="Definitely Not An App").get("error", ""))

        state = user("state")
        check("the user's app stayed active", state["active"] and state["losses"] <= 2, state)
        check("the user's pointer never moved", state["pointer"] == start["pointer"], (start, state))
        check("no stray clicks or keys reached it", state["clicks"] == 0 and state["text"].endswith("same time."), state)

        print("\nslowest: " + ", ".join(f"{k} {v * 1000:.0f} ms" for k, v in sorted(engine.slowest.items())))
    finally:
        if user:
            user.process.kill()
        engine.process.stdin.close()
        engine.process.wait(timeout=5)
        chrome.terminate()
        chrome.wait(timeout=10)
        subprocess.run(["pbcopy"], input=saved, text=True)
    print(f"\n{failures} failures")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
