export interface ScreenElement {
  role: string;
  label: string;
}

const LINE = /^\[(\d+)\] ([a-z ]+?)(?: "(.*?)")?(?: = "(.*)")?((?: \([a-z ]+\))*)$/;

/** Knows every element seen so far, and describes a screen by what changed since the previous one. */
export class ScreenMemory {
  readonly #elements = new Map<number, ScreenElement>();
  #previous: { header: string; lines: string[] } | undefined;

  learn(text: string): void {
    for (const line of text.split("\n")) {
      const match = LINE.exec(line);
      if (match) this.#elements.set(Number(match[1]), { role: match[2] ?? "", label: match[3] ?? "" });
    }
  }

  element(id: number): ScreenElement | undefined {
    return this.#elements.get(id);
  }

  /** Forget what Claude has been shown, for a new conversation. */
  restart(): void {
    this.#previous = undefined;
  }

  /**
   * The text to show Claude. Element ids never change, so when most of the window is as before only the
   * differences are sent: that is quicker to read and keeps long sessions short.
   */
  render(screen: string): string {
    const lines = screen.split("\n");
    const firstElement = lines.findIndex((line) => line.startsWith("["));
    const split = firstElement < 0 ? lines.length : firstElement;
    const header = lines.slice(0, split).join("\n");
    const body = lines.slice(split);
    const previous = this.#previous;
    this.#previous = { header, lines: body };
    if (!previous || previous.header.split("\n")[0] !== lines[0]) return screen;

    const before = new Set(previous.lines);
    const now = new Set(body);
    const added = body.filter((line) => !before.has(line));
    const gone = previous.lines.filter((line) => !now.has(line));
    if (!added.length && !gone.length) return `${header}\n(Nothing else changed.)`;
    if (added.length > body.length * 0.5) return screen;

    const addedIds = new Set(added.map(idOf));
    const goneIds = gone.map(idOf).filter((id) => id && !addedIds.has(id));
    let text = `${header}\n(Only what changed is listed. Everything else is as before.)`;
    if (added.length) text += `\n${added.join("\n")}`;
    if (goneIds.length) text += `\nNo longer visible: ${goneIds.join(" ")}`;
    return text;
  }
}

function idOf(line: string): string {
  return /^\[\d+\]/.exec(line)?.[0] ?? "";
}
