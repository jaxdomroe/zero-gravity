import assert from "node:assert/strict";
import { test } from "node:test";
import { answerIn, reflexFor } from "../src/reflexes.ts";

const APPS = ["Google Chrome", "Notes", "Messages", "Spotify", "System Settings", "Visual Studio Code"];
const run = (speech: string) => {
  const reflex = reflexFor(speech, APPS);
  return reflex && `${reflex.method} ${Object.values(reflex.parameters).join(" ")}`;
};

test("opens apps and websites at once", () => {
  assert.equal(run("Open Google Chrome."), "open_app Google Chrome");
  assert.equal(run("can you please open Chrome"), "open_app Google Chrome");
  assert.equal(run("open the Notes app"), "open_app Notes");
  assert.equal(run("Go to wikipedia.org"), "open_url https://wikipedia.org");
  assert.equal(run("go to wikipedia dot org"), "open_url https://wikipedia.org");
  assert.equal(run("go to YouTube"), "open_url https://youtube.com");
  assert.equal(run("open Spotify"), "open_app Spotify");
});

test("scrolls at once", () => {
  assert.equal(run("scroll down"), "scroll down page");
  assert.equal(run("Scroll down a bit."), "scroll down little");
  assert.equal(run("scroll all the way down"), "scroll down end");
  assert.equal(run("scroll to the top"), "scroll up end");
});

test("leaves anything with more to it to Claude", () => {
  for (const speech of ["open messages from mom", "open the second result", "open a new tab", "go to the next page", "go to settings on the website", "scroll down to the footer", "scroll down until you see prices", "open example.comedy", "open Photoshop"])
    assert.equal(run(speech), undefined, speech);
});

test("recognises answers", () => {
  for (const speech of ["Yes.", "yeah go ahead", "okay", "Yes, please.", "do it", "send it"]) assert.equal(answerIn(speech), true, speech);
  for (const speech of ["No.", "nope", "don't", "no, not that one", "cancel", "stop", "wait"]) assert.equal(answerIn(speech), false, speech);
  for (const speech of ["yes and also delete the rest", "open Chrome", "know what", "okay now open the other one"]) assert.equal(answerIn(speech), undefined, speech);
});
