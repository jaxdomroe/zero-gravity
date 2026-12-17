import assert from "node:assert/strict";
import { test } from "node:test";
import type { CommandResult } from "../src/protocol.ts";
import { ScreenReads } from "../src/screen-reads.ts";

/** Reads that finish only when told to, on a clock that moves only when told to. */
function setup() {
  let time = 10_000;
  const pending: ((result: CommandResult) => void)[] = [];
  let count = 0;
  const reads = new ScreenReads(
    () => {
      const n = ++count;
      return new Promise<CommandResult>((resolve) => pending.push(() => resolve({ ok: true, screen: `screen ${n}` })));
    },
    () => time,
  );
  return {
    reads,
    count: () => count,
    finishAll: () => pending.splice(0).forEach((finish) => finish({ ok: true })),
    wait: (ms: number) => (time += ms),
    now: () => time,
  };
}

test("waits for the read that began when the user stopped talking", async () => {
  const { reads, count, finishAll, wait } = setup();
  void reads.start(); // The key went down.
  finishAll();
  await new Promise((resolve) => setImmediate(resolve)); // Let the read count as finished.
  wait(3000); // A long sentence.
  reads.paused();
  wait(300); // Then the instruction arrives.
  const screen = reads.forRequest({ ok: true, screen: "screen 1" }, 10_100);
  finishAll();
  assert.equal((await screen).screen, "screen 2");
  assert.equal(count(), 2, "no third read");
});

test("never runs two reads where one will do", () => {
  const { reads, count } = setup();
  void reads.start();
  void reads.start();
  reads.paused();
  assert.equal(count(), 1);
});

test("uses a screen that is still fresh", async () => {
  const { reads, count, now } = setup();
  const last = { ok: true, screen: "recent" };
  assert.equal((await reads.forRequest(last, now() - 500)).screen, "recent");
  assert.equal(count(), 0);
});

test("reads again when the screen is old and nothing newer is on its way", async () => {
  const { reads, count, finishAll, now } = setup();
  const screen = reads.forRequest({ ok: true, screen: "old" }, now() - 5000);
  finishAll();
  assert.equal((await screen).screen, "screen 1");
  assert.equal(count(), 1);
});

test("does not trust a read that began long before the user stopped talking", async () => {
  const { reads, count, finishAll, wait, now } = setup();
  void reads.start(); // Still under way: a slow app.
  wait(4000);
  const screen = reads.forRequest({ ok: true, screen: "old" }, now() - 5000);
  assert.equal(count(), 2, "a fresh read follows the slow one");
  finishAll();
  assert.equal((await screen).screen, "screen 2");
});
