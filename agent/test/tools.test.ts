import assert from "node:assert/strict";
import { test } from "node:test";
import { Confirmations } from "../src/confirm.ts";
import { Desktop } from "../src/desktop.ts";
import { LiveTyping } from "../src/live-typing.ts";
import type { CommandResult } from "../src/protocol.ts";
import { Replies } from "../src/replies.ts";
import { Toolbox } from "../src/tools.ts";

const SCREEN = 'App: Notes\n[1] button "New"\n[2] button "Share"';

/** A toolbox on a fake Mac that records each command and answers as `answer` says. */
function setUp(answer: (method: string, parameters: Record<string, unknown>) => CommandResult, { automatic = false, allow = false } = {}) {
  const commands: { method: string; parameters: Record<string, unknown> }[] = [];
  const desktop: Desktop = new Desktop((message) => {
    if (message.type !== "do") return;
    commands.push({ method: message.method, parameters: message.parameters });
    const result = answer(message.method, message.parameters);
    setImmediate(() => desktop.receive(message.id, result));
  });
  const replies = new Replies();
  const questions: string[] = [];
  const confirmations: Confirmations = new Confirmations((message) => {
    if (message.type !== "confirm") return;
    questions.push(message.title);
    setImmediate(() => confirmations.answer(message.id, allow));
  });
  const toolbox = new Toolbox({
    desktop,
    confirmations,
    typing: new LiveTyping(desktop, () => true),
    spoken: () => "",
    automatic: () => automatic,
    acting: () => {},
    batchOf: (callId) => replies.batchOf(callId),
    followed: (callId) => replies.followed(callId),
  });
  const tools = toolbox.tools();
  /** Claude's reply: these calls, all arrived in full before the first one runs. */
  const reply = (batch: number, ...calls: [string, string, Record<string, unknown>][]) => {
    for (const [id] of calls) {
      replies.opened(id, batch);
      replies.closed(id);
    }
    return Promise.all(
      calls.map(([id, name, input]) => {
        const definition = tools.find((candidate) => candidate.name === name);
        assert.ok(definition, name);
        return definition.handler(input as never, { _meta: { "claudecode/toolUseId": id } });
      }),
    );
  };
  return { commands, reply, questions };
}

const textOf = (result: { content: unknown[] }) =>
  result.content.map((part) => ((part as { type: string }).type === "text" ? (part as { text: string }).text : "")).join("\n");

const fine = (_method: string, parameters: Record<string, unknown>): CommandResult =>
  parameters["screen"] === false
    ? { ok: true, app: "Notes", bundle: "com.apple.Notes", url: "" }
    : { ok: true, app: "Notes", bundle: "com.apple.Notes", url: "", screen: SCREEN };

test("only the last call of a reply reads the screen", async () => {
  const { commands, reply } = setUp(fine);
  const [first, second, last] = await reply(
    1,
    ["a", "click", { target: "New", id: 1 }],
    ["b", "press", { keys: "cmd+b" }],
    ["c", "scroll", { direction: "down", amount: "page" }],
  );
  assert.deepEqual(commands.map(({ method, parameters }) => [method, parameters["screen"]]), [
    ["click", false],
    ["press", false],
    ["scroll", undefined],
  ]);
  assert.equal(textOf(first!), "Done.");
  assert.equal(textOf(second!), "Done.");
  assert.match(textOf(last!), /<screen>/);
});

test("a call on its own reads the screen as before", async () => {
  const { commands, reply } = setUp(fine);
  const [only] = await reply(1, ["a", "click", { target: "New", id: 1 }]);
  assert.equal(commands[0]?.parameters["screen"], undefined);
  assert.match(textOf(only!), /<screen>/);
});

test("a failure after a call without the screen shows the screen as it is now", async () => {
  const { commands, reply } = setUp((method, parameters) =>
    method === "press" ? { ok: false, error: "That key does not exist." } : fine(method, parameters),
  );
  const [, failed, skipped] = await reply(
    1,
    ["a", "click", { target: "New", id: 1 }],
    ["b", "press", { keys: "cmd+nothing" }],
    ["c", "click", { target: "Share", id: 2 }],
  );
  assert.deepEqual(commands.map(({ method }) => method), ["click", "press", "screen"]);
  assert.equal(failed!.isError, true);
  assert.match(textOf(failed!), /That key does not exist\.[\s\S]*<screen>/);
  assert.match(textOf(skipped!), /step before it failed/);
});

test("a failure in a reply that left nothing out reads nothing more", async () => {
  const { commands, reply } = setUp(() => ({ ok: false, error: "No window." }));
  const [only] = await reply(1, ["a", "scroll", { direction: "down", amount: "page" }]);
  assert.deepEqual(commands.map(({ method }) => method), ["scroll"]);
  assert.equal(textOf(only!), "No window.");
});

test("manual mode asks before sending", async () => {
  const { commands, reply, questions } = setUp(fine);
  const [result] = await reply(1, ["a", "click", { target: "Send" }]);
  assert.deepEqual(questions, ["Send this?"]);
  assert.equal(result!.isError, true);
  assert.ok(!commands.some(({ method }) => method === "click"));
});

test("automatic mode sends without asking", async () => {
  const { commands, reply, questions } = setUp(fine, { automatic: true });
  await reply(1, ["a", "click", { target: "Send" }]);
  assert.deepEqual(questions, []);
  assert.ok(commands.some(({ method }) => method === "click"));
});

test("automatic mode still asks before spending money", async () => {
  const { commands, reply, questions } = setUp(fine, { automatic: true, allow: true });
  await reply(1, ["a", "click", { target: "Buy now" }]);
  assert.deepEqual(questions, ["Spend money?"]);
  assert.ok(commands.some(({ method }) => method === "click"));
});

test("windows can be moved to another display", async () => {
  const { commands, reply } = setUp(fine);
  await reply(1, ["a", "window", { action: "left", display: 2 }], ["b", "window", { action: "maximize" }]);
  assert.deepEqual(commands.map(({ method, parameters }) => [method, parameters["action"], parameters["display"]]), [
    ["window", "left", 2],
    ["window", "maximize", undefined],
  ]);
});

test("the list of displays reaches Claude as text", async () => {
  const listing = "2 displays, numbered from left to right:\n1. “LG”: 27 inches";
  const { reply } = setUp((method, parameters) => (method === "displays" ? { ok: true, displays: listing } : fine(method, parameters)));
  const [result] = await reply(1, ["a", "displays", {}]);
  assert.equal(textOf(result!), listing);
});
