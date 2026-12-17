import assert from "node:assert/strict";
import { test } from "node:test";
import { Desktop } from "../src/desktop.ts";
import type { CommandResult } from "../src/protocol.ts";
import { Replies } from "../src/replies.ts";

test("a call followed by a complete one in the same reply can leave out the screen", () => {
  const replies = new Replies();
  replies.opened("a", 1);
  replies.closed("a");
  replies.opened("b", 1);
  replies.closed("b");
  assert.equal(replies.followed("a"), true);
  assert.equal(replies.followed("b"), false, "the last call shows the screen");
});

test("a call is only followed once the next one has arrived in full", () => {
  const replies = new Replies();
  replies.opened("a", 1);
  replies.closed("a");
  assert.equal(replies.followed("a"), false, "nothing after it yet");
  replies.opened("b", 1);
  assert.equal(replies.followed("a"), false, "the next call is still being written");
  replies.closed("b");
  assert.equal(replies.followed("a"), true);
});

test("calls of other replies and unknown calls do not count", () => {
  const replies = new Replies();
  replies.opened("a", 1);
  replies.closed("a");
  replies.opened("b", 2);
  replies.closed("b");
  assert.equal(replies.followed("a"), false);
  assert.equal(replies.followed("unknown"), false);
  assert.equal(replies.batchOf("b"), 2);
  assert.equal(replies.batchOf("unknown"), -1);
  replies.clear();
  assert.equal(replies.batchOf("a"), -1);
});

/** A desktop that answers each command with the given result. */
function desktopAnswering(results: CommandResult[]): Desktop {
  const desktop: Desktop = new Desktop((message) => {
    if (message.type !== "do") return;
    const result = results.shift() ?? { ok: true };
    setImmediate(() => desktop.receive(message.id, result));
  });
  return desktop;
}

test("an answer without the screen still updates the app and page the safety checks go by", async () => {
  const desktop = desktopAnswering([
    { ok: true, app: "Notes", bundle: "com.apple.Notes", url: "", screen: "App: Notes\n[1] button \"New\"", user_app: "Xcode" },
    { ok: true, app: "Google Chrome", bundle: "com.google.Chrome", url: "https://mail.google.com/", behind: false },
  ]);
  await desktop.run("begin");
  const shownAt = desktop.lastAt;
  await desktop.run("open_url", { url: "mail.google.com", screen: false });
  assert.equal(desktop.last.bundle, "com.google.Chrome");
  assert.equal(desktop.last.url, "https://mail.google.com/");
  assert.equal(desktop.last.user_app, "Xcode", "what only the start of a request knows is kept");
  assert.equal(desktop.last.screen, undefined, "the old screen no longer shows what is there");
  assert.equal(desktop.lastAt, shownAt, "no new screen was seen");
});

test("answers that are not about the window leave it alone", async () => {
  const desktop = desktopAnswering([
    { ok: true, app: "Notes", bundle: "com.apple.Notes", url: "", screen: "App: Notes" },
    { ok: true },
    { ok: false, error: "No such element", app: "Safari", bundle: "com.apple.Safari" },
  ]);
  await desktop.run("begin");
  await desktop.run("show");
  await desktop.run("click", { id: 9 });
  assert.equal(desktop.last.bundle, "com.apple.Notes");
  assert.equal(desktop.last.screen, "App: Notes");
});
