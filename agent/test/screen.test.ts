import assert from "node:assert/strict";
import { test } from "node:test";
import { ScreenMemory } from "../src/screen.ts";

const SCREEN = `App: Chrome
Window: Test
[1] button "Back" (disabled)
[2] field "Email" = "a@b.c" (focused)
[3] text area "Notes"
[4] menu button "Say "hi""
[5] link "Home"
[6] link "About"
Page sections:
[7] footer (off screen)`;

test("knows the elements", () => {
  const memory = new ScreenMemory();
  memory.learn(SCREEN);
  assert.deepEqual(memory.element(1), { role: "button", label: "Back" });
  assert.deepEqual(memory.element(2), { role: "field", label: "Email" });
  assert.deepEqual(memory.element(3), { role: "text area", label: "Notes" });
  assert.deepEqual(memory.element(4), { role: "menu button", label: 'Say "hi"' });
  assert.deepEqual(memory.element(7), { role: "footer", label: "" });
  assert.equal(memory.element(99), undefined);
});

test("shows the whole screen once and then only changes", () => {
  const memory = new ScreenMemory();
  assert.equal(memory.render(SCREEN), SCREEN);
  assert.match(memory.render(SCREEN), /Nothing else changed/);
  const next = memory.render(SCREEN.replace('[5] link "Home"\n', "").replace('= "a@b.c" (focused)', '= "x@y.z"'));
  assert.match(next, /\[2\] field "Email" = "x@y\.z"/);
  assert.match(next, /No longer visible: \[5\]/);
  assert.doesNotMatch(next, /About/);
});

test("shows everything again in another app or after a restart", () => {
  const memory = new ScreenMemory();
  memory.render(SCREEN);
  const other = SCREEN.replace("App: Chrome", "App: Notes");
  assert.equal(memory.render(other), other);
  memory.restart();
  assert.equal(memory.render(other), other);
});
