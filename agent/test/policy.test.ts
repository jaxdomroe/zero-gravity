import assert from "node:assert/strict";
import { test } from "node:test";
import { checkClick, checkKeys, checkMenu, checkShell, checkSubmit, type Context } from "../src/policy.ts";

const at = (spoken: string, more: Partial<Context> = {}): Context => ({ spoken, app: "App", bundle: "com.example.app", url: "", ...more });
const button = (label: string) => ({ role: "button", label });

test("ordinary clicks need no permission", () => {
  for (const label of ["Search", "Next", "Open", "Add to cart", "Checkout", "Settings", "Sent", "Resend options", "Show more", "Like"])
    assert.equal(checkClick("it", button(label), at("click it")), undefined, label);
  assert.equal(checkClick("field", { role: "field", label: "Send to" }, at("x")), undefined);
});

test("spending money always needs a yes", () => {
  for (const label of ["Buy now", "Place your order", "Pay $20", "Confirm payment", "Send money"])
    assert.equal(checkClick("it", button(label), at("buy it, pay and place the order"))?.title, "Spend money?", label);
});

test("deleting for good always needs a yes", () => {
  for (const label of ["Delete account", "Empty Trash", "Delete Immediately", "Don’t Save"])
    assert.equal(checkClick("it", button(label), at("delete it"))?.title, "Delete this for good?", label);
});

test("sending and deleting need a yes unless the user asked for it", () => {
  for (const spoken of ["send it", "email Sam that I am late", "open Messages. and text mom good night", "write a post and publish it", "reply to the first one saying yes", "can you send the email"])
    assert.equal(checkClick("it", button("Send"), at(spoken)), undefined, spoken);
  for (const spoken of ["write an email to Sam", "open the text", "type some text", "read me the last post", "write it. don't send", "click the message"])
    assert.equal(checkClick("it", button("Send"), at(spoken))?.title, "Send this?", spoken);
  assert.equal(checkClick("it", button("Send"), at("write a reply, but don't send it yet"))?.title, "Send this?");
  assert.equal(checkClick("it", button("Post"), at("write something about cats"))?.title, "Send this?");
  assert.equal(checkClick("it", button("Delete"), at("open the first one"))?.title, "Delete this?");
  assert.equal(checkClick("it", button("Delete"), at("delete the first one")), undefined);
});

test("what is on screen counts, not what Claude calls it", () => {
  assert.equal(checkClick("the harmless button", button("Buy now"), at("click it"))?.title, "Spend money?");
  assert.equal(checkClick("Pay button", undefined, at("click it"))?.title, "Spend money?");
});

test("Return sends messages and runs commands", () => {
  const chat = { bundle: "com.apple.MobileSMS", app: "Messages" };
  assert.equal(checkSubmit("hi", at("write hi", chat))?.title, "Send this?");
  assert.equal(checkSubmit("hi", at("text Sam hi", chat)), undefined);
  assert.equal(checkSubmit("cats", at("search for cats", { url: "https://www.google.com/" })), undefined);
  assert.equal(checkSubmit("hi", at("say hi", { url: "https://mail.google.com/mail/u/0/" }))?.title, "Send this?");
  assert.equal(checkSubmit("rm -rf x", at("run it", { bundle: "com.apple.Terminal" }))?.title, "Run this command?");
  assert.equal(checkSubmit("ls", at("run it", { bundle: "com.apple.Terminal" })), undefined);
  assert.equal(checkKeys("enter", at("write hi", chat))?.title, "Send this?");
});

test("shortcuts and menus that delete", () => {
  const finder = { bundle: "com.apple.finder" };
  assert.equal(checkKeys("cmd+delete", at("clean up", finder))?.title, "Delete this?");
  assert.equal(checkKeys("cmd+shift+delete", at("delete everything", finder))?.title, "Delete this for good?");
  assert.equal(checkKeys("cmd+c", at("copy")), undefined);
  assert.equal(checkMenu("Finder > Empty Trash…", at("empty the trash"))?.title, "Delete this for good?");
  assert.equal(checkMenu("File > Save", at("save")), undefined);
});

test("only commands that look at things run without asking", () => {
  for (const command of ["ls -la ~/Desktop", "sw_vers", "osascript -e 'set volume output volume 40'", "pmset -g batt"])
    assert.equal(checkShell(command), undefined, command);
  for (const command of ["rm a", "ls; rm a", "ls $(rm a)", "cat ~/.ssh/id_rsa", "mv a b", "ls > a", "ls\nrm a", "curl example.com", "find . -delete", "osascript -e 'tell app \"Finder\" to delete'"])
    assert.ok(checkShell(command), command);
});
