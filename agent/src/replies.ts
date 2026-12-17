/**
 * Which of Claude's replies each tool call belongs to, and which calls come after it in that reply.
 *
 * Claude plans all the calls in one reply before any of them runs, so it never looks at the screen between them.
 * Reading the screen after a call that is followed by another one only costs time and words.
 */
export class Replies {
  readonly #batchOf = new Map<string, number>();
  readonly #calls = new Map<number, { id: string; complete: boolean }[]>();

  /** A call has started to arrive. */
  opened(callId: string, batch: number): void {
    this.#batchOf.set(callId, batch);
    const calls = this.#calls.get(batch) ?? [];
    calls.push({ id: callId, complete: false });
    this.#calls.set(batch, calls);
  }

  /** All of a call's arguments have arrived. */
  closed(callId: string): void {
    const batch = this.#batchOf.get(callId);
    const call = batch === undefined ? undefined : this.#calls.get(batch)?.find((entry) => entry.id === callId);
    if (call) call.complete = true;
  }

  /** The reply a call belongs to, or -1 if it is unknown. */
  batchOf(callId: string): number {
    return this.#batchOf.get(callId) ?? -1;
  }

  /**
   * True only if another call of the same reply has already arrived in full, so it is certain to come next.
   * Anything less certain, such as a call that is still being written or a call that is not known, counts as last.
   */
  followed(callId: string): boolean {
    const batch = this.#batchOf.get(callId);
    if (batch === undefined) return false;
    const calls = this.#calls.get(batch) ?? [];
    const at = calls.findIndex((entry) => entry.id === callId);
    return at >= 0 && calls.slice(at + 1).some((entry) => entry.complete);
  }

  clear(): void {
    this.#batchOf.clear();
    this.#calls.clear();
  }
}
