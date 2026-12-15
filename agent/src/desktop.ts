import type { CommandResult, Outgoing } from "./protocol.ts";
import { ScreenMemory } from "./screen.ts";

/** Sends commands to the app and remembers what the screen looked like after the last one. */
export class Desktop {
  readonly memory = new ScreenMemory();
  last: CommandResult = { ok: true };
  lastAt = 0;

  readonly #send: (message: Outgoing) => void;
  readonly #waiting = new Map<number, (result: CommandResult) => void>();
  #nextId = 1;

  constructor(send: (message: Outgoing) => void) {
    this.#send = send;
  }

  /** Resolves with the outcome. Failures are part of the result, so this never rejects. */
  run(method: string, parameters: Record<string, unknown> = {}): Promise<CommandResult> {
    const id = this.#nextId++;
    return new Promise((resolve) => {
      this.#waiting.set(id, resolve);
      this.#send({ type: "do", id, method, parameters });
    });
  }

  receive(id: number, result: CommandResult): void {
    const resolve = this.#waiting.get(id);
    this.#waiting.delete(id);
    if (result.screen) {
      this.last = result;
      this.lastAt = Date.now();
      this.memory.learn(result.screen);
    }
    if (typeof result["matches"] === "string") this.memory.learn(result["matches"]);
    resolve?.(result);
  }
}
