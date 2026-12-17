import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { changesConversation, DEFAULTS, loadSettings } from "../src/settings.ts";

function file(content: string): string {
  const path = join(mkdtempSync(join(tmpdir(), "zero-gravity-")), "settings.json");
  writeFileSync(path, content);
  return path;
}

test("no file means the defaults", () => {
  const settings = loadSettings("/nonexistent/settings.json");
  assert.equal(settings.model, DEFAULTS.model);
  assert.equal(settings.effort, DEFAULTS.effort);
});

test("reads a chosen model and effort", () => {
  const settings = loadSettings(file(JSON.stringify({ model: "claude-opus-5-5", effort: "xhigh", listening: "always_on" })));
  assert.equal(settings.model, "claude-opus-5-5");
  assert.equal(settings.effort, "xhigh");
  assert.equal(settings.listening, "always_on");
});

test("one value that cannot be used leaves the others alone", () => {
  const settings = loadSettings(file(JSON.stringify({ model: "claude-haiku-5-5", effort: "enormous" })));
  assert.equal(settings.model, "claude-haiku-5-5");
  assert.equal(settings.effort, DEFAULTS.effort);
});

test("a broken file means the defaults", () => {
  assert.equal(loadSettings(file("{ model: ")).model, DEFAULTS.model);
});

test("only a different model, effort or billing needs a new conversation", () => {
  const before = loadSettings(file("{}"));
  assert.equal(changesConversation(before, { ...before }), false);
  assert.equal(changesConversation(before, { ...before, effort: "high" }), true);
  assert.equal(changesConversation(before, { ...before, model: "claude-opus-5-5" }), true);
});
