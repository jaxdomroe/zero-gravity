import type { Desktop } from "./desktop.ts";
import { PartialJsonObject } from "./partial-json.ts";
import type { CommandResult } from "./protocol.ts";

interface Call {
  id: string;
  json: PartialJsonObject;
  /** Earlier actions in the same reply that have to finish before typing may start. */
  after: Set<string>;
  begun?: Promise<CommandResult>;
  sent: number;
}

/**
 * Types text on screen while Claude is still writing it.
 *
 * Claude's `type_text` calls arrive in fragments. As soon as it is known where the text goes, and everything
 * Claude asked for before it is done, each fragment goes straight to the keyboard.
 */
export class LiveTyping {
  readonly #desktop: Desktop;
  readonly #calls = new Map<string, Call>();
  /** Where typing must wait for the complete text, such as a terminal, in which a line break runs a command. */
  readonly #allowed: () => boolean;

  readonly #started: () => void;

  constructor(desktop: Desktop, allowed: () => boolean, started: () => void = () => {}) {
    this.#desktop = desktop;
    this.#allowed = allowed;
    this.#started = started;
  }

  open(id: string, after: Iterable<string>): void {
    this.#calls.set(id, { id, json: new PartialJsonObject(), after: new Set(after), sent: 0 });
  }

  feed(id: string, fragment: string): void {
    const call = this.#calls.get(id);
    if (!call) return;
    call.json.feed(fragment);
    this.#advance(call);
  }

  /** Reports that another action has finished. */
  finished(id: string): void {
    for (const call of this.#calls.values()) if (call.after.delete(id)) this.#advance(call);
  }

  /** An action did not work, so nothing that was meant to follow it may be typed. */
  failed(id: string): void {
    for (const call of this.#calls.values()) if (call.after.has(id)) this.#calls.delete(call.id);
  }

  /** Called with the complete text. Types whatever has not been typed yet and waits until it is on screen. */
  async complete(id: string, input: { into: number; replace: boolean; text: string }): Promise<CommandResult> {
    const call = this.#calls.get(id) ?? { id, json: new PartialJsonObject(), after: new Set<string>(), sent: 0 };
    this.#calls.delete(id);
    call.begun ??= this.#begin(input.into, input.replace);
    const begun = await call.begun;
    if (!begun.ok) return begun;
    if (call.sent < input.text.length) void this.#desktop.run("type_add", { text: input.text.slice(call.sent) });
    return this.#desktop.run("type_end");
  }

  cancel(): void {
    this.#calls.clear();
  }

  #begin(into: number, replace: boolean): Promise<CommandResult> {
    this.#started();
    return this.#desktop.run("type_begin", { into, replace });
  }

  #advance(call: Call): void {
    const { fields, open } = call.json;
    const text = open?.key === "text" ? open.text : typeof fields["text"] === "string" ? fields["text"] : "";
    if (!text || call.after.size) return;
    // Without knowing where the text goes there is nothing to do but wait for the rest.
    if (typeof fields["into"] !== "number" || typeof fields["replace"] !== "boolean") return;
    if (!call.begun) {
      if (!this.#allowed()) return;
      call.begun = this.#begin(fields["into"], fields["replace"]);
    }
    if (text.length === call.sent) return;
    const fresh = text.slice(call.sent);
    call.sent = text.length;
    void call.begun.then((begun) => {
      if (begun.ok) void this.#desktop.run("type_add", { text: fresh });
    });
  }
}
