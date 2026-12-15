import assert from "node:assert/strict";
import { test } from "node:test";
import { PartialJsonObject } from "../src/partial-json.ts";

const SAMPLE = { into: 12, replace: false, text: 'Line "one"\n\\ two — 👩‍🚀   end\\', submit: true, from: { id: 3, label: 'a "}" \\' }, list: [1, "]"], none: null };

test("reads the same object however it is cut up", () => {
  for (const json of [JSON.stringify(SAMPLE), JSON.stringify(SAMPLE, null, 2), JSON.stringify(SAMPLE).replace("👩", "\\ud83d\\udc69")])
    for (let size = 1; size < 12; size++) {
      const parser = new PartialJsonObject();
      for (let i = 0; i < json.length; i += size) parser.feed(json.slice(i, i + size));
      assert.deepEqual(parser.fields, SAMPLE);
    }
});

test("hands out text before it is complete, without half characters", () => {
  const parser = new PartialJsonObject();
  parser.feed('{"into": 4, "replace": false, "text": "Hi \\u26');
  assert.equal(parser.fields["into"], 4);
  assert.deepEqual(parser.open, { key: "text", text: "Hi " });
  parser.feed("05 \\ud83d");
  assert.equal(parser.open?.text, "Hi ★ ".replace("★", "★"));
  parser.feed("\\ude00!");
  assert.equal(parser.open?.text, "Hi ★ 😀!");
});

test("understands an empty object", () => {
  const parser = new PartialJsonObject();
  parser.feed("{}");
  assert.deepEqual(parser.fields, {});
});
