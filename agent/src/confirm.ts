import type { Question } from "./policy.ts";
import type { Outgoing } from "./protocol.ts";
import { answerIn } from "./reflexes.ts";

const PATIENCE = 45_000;

/** Asks the user before something that is hard to undo. They can answer by voice or with a button. */
export class Confirmations {
  readonly #send: (message: Outgoing) => void;
  #open: { id: number; settle: (answer: boolean | "silence") => void } | undefined;
  #nextId = 1;

  constructor(send: (message: Outgoing) => void) {
    this.#send = send;
  }

  /** @returns their answer, or "silence" if none came. */
  ask(question: Question): Promise<boolean | "silence"> {
    this.#open?.settle(false);
    const id = this.#nextId++;
    return new Promise((resolve) => {
      const settle = (answer: boolean | "silence"): void => {
        clearTimeout(timer);
        this.#open = undefined;
        this.#send({ type: "confirm_done", id });
        resolve(answer);
      };
      const timer = setTimeout(() => settle("silence"), PATIENCE);
      this.#open = { id, settle };
      this.#send({ type: "confirm", id, ...question });
    });
  }

  answer(id: number, allow: boolean): void {
    if (this.#open?.id === id) this.#open.settle(allow);
  }

  /**
   * Offers what the user just said as an answer.
   * @returns true if that settles it, false if the words are a new instruction that still has to be followed.
   */
  hear(speech: string): boolean {
    if (!this.#open) return false;
    const allow = answerIn(speech);
    this.#open.settle(allow === true); // Moving on to something else is a no as well.
    return allow === true || (allow === false && speech.trim().split(/\s+/).length <= 3);
  }

  cancel(): void {
    this.#open?.settle(false);
  }
}
