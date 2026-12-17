import type { CommandResult } from "./protocol.ts";

/** A screen this old is still good enough to start a request with, as long as nothing newer is on its way. */
export const STILL_FRESH = 1500;

/** The longest a pause notice can come before the instruction it belongs to: the app cuts after 1.8 s at most. */
const PAUSE_TO_INSTRUCTION = 2500;

interface Read {
  promise: Promise<CommandResult>;
  startedAt: number;
  done: boolean;
}

/**
 * Reads the screen for the start of a request, as early as that can be done without reading it too early.
 *
 * Reading the screen takes a while. Done after the instruction arrives, it holds up Claude. So it starts as soon as
 * the user stops talking, and the request then waits for that read instead of starting another one.
 */
export class ScreenReads {
  readonly #read: () => Promise<CommandResult>;
  readonly #now: () => number;
  #latest: Read | undefined;
  /** When the user last stopped talking. */
  #pausedAt = -Infinity;

  constructor(read: () => Promise<CommandResult>, now: () => number = Date.now) {
    this.#read = read;
    this.#now = now;
  }

  /** Reads the screen, unless a read is under way already: that one is just as fresh. */
  start(): Promise<CommandResult> {
    if (this.#latest && !this.#latest.done) return this.#latest.promise;
    return this.#begin();
  }

  /** The user stopped talking, so what is on screen now is what their words are about. */
  paused(): void {
    this.#pausedAt = this.#now();
    void this.start();
  }

  /**
   * The screen to start a request with.
   * @param last     the latest screen there is, from whatever command produced it.
   * @param lastAt   when that arrived.
   */
  async forRequest(last: CommandResult, lastAt: number): Promise<CommandResult> {
    const latest = this.#latest;
    // Started once the user stopped talking before this instruction, or only just now: it shows what they meant.
    const now = this.#now();
    const afterPause = now - this.#pausedAt <= PAUSE_TO_INSTRUCTION;
    const recent = latest && ((afterPause && latest.startedAt >= this.#pausedAt) || now - latest.startedAt <= STILL_FRESH);
    if (latest && !latest.done && recent) {
      const result = await latest.promise;
      if (result.screen) return result;
    }
    if (last.screen && this.#now() - lastAt <= STILL_FRESH) return last;
    // Anything still running started too long ago. The app does one command at a time, so this one follows it.
    return this.#begin();
  }

  #begin(): Promise<CommandResult> {
    const read: Read = { promise: this.#read(), startedAt: this.#now(), done: false };
    void read.promise.then(() => (read.done = true));
    this.#latest = read;
    return read.promise;
  }
}
