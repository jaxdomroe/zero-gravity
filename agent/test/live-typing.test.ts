import assert from "node:assert/strict";
import { test } from "node:test";
import { Desktop } from "../src/desktop.ts";
import { LiveTyping } from "../src/live-typing.ts";
import type { CommandResult } from "../src/protocol.ts";

/** A desktop that records what it is told and succeeds unless told otherwise. */
function fake(outcome: (method: string) => CommandResult = () => ({ ok: true }), allowed = true) {
  const log: string[] = [];
  const desktop: Desktop = new Desktop((message) => {
    if (message.type !== "do") return;
    const { method, parameters, id } = message;
    log.push(method === "type_add" ? `add ${parameters["text"]}` : method === "type_begin" ? `begin ${parameters["into"]}` : method);
    setImmediate(() => desktop.receive(id, outcome(method)));
  });
  return { log, typing: new LiveTyping(desktop, () => allowed) };
}
const settle = () => new Promise((resolve) => setTimeout(resolve, 10));
const typed = (log: string[]) => log.filter((entry) => entry.startsWith("add ")).map((entry) => entry.slice(4)).join("");

test("types while the text is still arriving", async () => {
  const { log, typing } = fake();
  typing.open("a", []);
  typing.feed("a", '{"into": 7, "replace": false, "text": "Hello');
  await settle();
  assert.deepEqual(log, ["begin 7", "add Hello"]);
  typing.feed("a", ' there"}');
  assert.ok((await typing.complete("a", { into: 7, replace: false, text: "Hello there" })).ok);
  assert.equal(typed(log), "Hello there");
  assert.equal(log.at(-1), "type_end");
});

test("waits for the actions before it", async () => {
  const { log, typing } = fake();
  typing.open("b", ["click"]);
  typing.feed("b", '{"into": 0, "replace": false, "text": "Hi"}');
  await settle();
  assert.deepEqual(log, []);
  typing.finished("click");
  await typing.complete("b", { into: 0, replace: false, text: "Hi" });
  assert.deepEqual(log, ["begin 0", "add Hi", "type_end"]);
});

test("types nothing after a failed action", async () => {
  const { log, typing } = fake();
  typing.open("b", ["click"]);
  typing.feed("b", '{"into": 0, "replace": false, "text": "Hi"}');
  typing.failed("click");
  typing.finished("click");
  await settle();
  assert.deepEqual(log, []);
});

test("types nothing into a field that refuses", async () => {
  const { log, typing } = fake((method) => (method === "type_begin" ? { ok: false, error: "password" } : { ok: true }));
  typing.open("c", []);
  typing.feed("c", '{"into": 1, "replace": false, "text": "secret"}');
  const result = await typing.complete("c", { into: 1, replace: false, text: "secret" });
  assert.equal(result.error, "password");
  assert.deepEqual(log, ["begin 1"]);
});

test("holds text back where typing live is not allowed", async () => {
  const { log, typing } = fake(undefined, false);
  typing.open("d", []);
  typing.feed("d", '{"into": 0, "replace": false, "text": "rm -rf"}');
  await settle();
  assert.deepEqual(log, []);
  await typing.complete("d", { into: 0, replace: false, text: "ls" });
  assert.equal(typed(log), "ls");
});
