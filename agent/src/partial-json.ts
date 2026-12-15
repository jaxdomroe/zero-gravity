export type JsonValue = string | number | boolean | null | object;

/**
 * Reads a flat JSON object while it is still being written, so that text can be used before it is complete.
 * Text is handed out in whole characters: escapes and surrogate pairs that arrive in two pieces are held back.
 */
export class PartialJsonObject {
  readonly fields: Record<string, JsonValue> = {};
  /** The part of the currently open string value that has arrived. */
  open: { key: string; text: string } | undefined;

  #state: "start" | "key" | "afterKey" | "value" | "string" | "raw" | "afterValue" | "end" = "start";
  #buffer = "";
  #key = "";
  #escape = "";
  #depth = 0;
  #rawInString = false;
  #held = "";

  feed(chunk: string): void {
    for (const c of chunk.split("")) this.#next(c);
  }

  #next(c: string): void {
    switch (this.#state) {
      case "start":
      case "afterValue":
        if (c === '"') {
          this.#state = "key";
          this.#buffer = "";
        } else if (c === "}") this.#state = "end";
        return;
      case "key": {
        const done = this.#character(c);
        if (done === undefined) return;
        if (done === END) {
          this.#key = this.#buffer;
          this.#state = "afterKey";
        } else this.#buffer += done;
        return;
      }
      case "afterKey":
        if (c === ":") this.#state = "value";
        return;
      case "value":
        if (/\s/.test(c)) return;
        if (c === '"') {
          this.open = { key: this.#key, text: "" };
          this.#state = "string";
          return;
        }
        this.#buffer = "";
        this.#depth = 0;
        this.#rawInString = false;
        this.#state = "raw";
        this.#raw(c);
        return;
      case "string": {
        const done = this.#character(c);
        if (done === undefined || !this.open) return;
        if (done === END) {
          this.fields[this.#key] = this.open.text + this.#held;
          this.#held = "";
          this.open = undefined;
          this.#state = "afterValue";
          return;
        }
        const text = this.#held + done;
        this.#held = /[\uD800-\uDBFF]$/.test(text) ? text.slice(-1) : "";
        this.open.text += this.#held ? text.slice(0, -1) : text;
        return;
      }
      case "raw":
        this.#raw(c);
        return;
      case "end":
        return;
    }
  }

  /** Decodes one character of a string: `undefined` while an escape is incomplete, `END` at the closing quote. */
  #character(c: string): string | typeof END | undefined {
    if (!this.#escape) {
      if (c === '"') return END;
      if (c !== "\\") return c;
      this.#escape = c;
      return undefined;
    }
    this.#escape += c;
    if (this.#escape[1] === "u" && this.#escape.length < 6) return undefined;
    const decoded = JSON.parse(`"${this.#escape}"`) as string;
    this.#escape = "";
    return decoded;
  }

  /** Collects numbers, booleans, null and nested values as they are, until they are complete. */
  #raw(c: string): void {
    if (this.#rawInString) {
      this.#buffer += c;
      if (c === '"' && !/(^|[^\\])(\\\\)*\\"$/.test(this.#buffer)) this.#rawInString = false;
      return;
    }
    if (this.#depth === 0 && (c === "," || c === "}")) {
      this.fields[this.#key] = JSON.parse(this.#buffer) as JsonValue;
      this.#state = c === "}" ? "end" : "afterValue";
      return;
    }
    if (c === '"') this.#rawInString = true;
    if (c === "{" || c === "[") this.#depth++;
    if (c === "}" || c === "]") this.#depth--;
    this.#buffer += c;
  }
}

const END = Symbol("end");
