import { readAccount, signIn } from "./account.ts";
import { Claude } from "./claude.ts";
import { Confirmations } from "./confirm.ts";
import { Desktop } from "./desktop.ts";
import { LiveTyping } from "./live-typing.ts";
import { isTerminal } from "./policy.ts";
import type { CommandResult, Incoming, Outgoing } from "./protocol.ts";
import { reflexFor } from "./reflexes.ts";
import { Replies } from "./replies.ts";
import { ScreenReads } from "./screen-reads.ts";
import { changesConversation, DEFAULTS, EFFORTS, loadSettings, MODELS } from "./settings.ts";
import { Toolbox } from "./tools.ts";

/** A conversation longer than this gets slower and uses up more of the user's plan, so a fresh one takes over. */
const LONG_CONVERSATION = 70_000;
/** After this long the user has most likely moved on to something else. */
const FORGET_AFTER = 10 * 60_000;
const REMEMBERED_REQUESTS = 8;

/** Brings everything together: hears instructions, acts on the simple ones and gives the rest to Claude. */
export class Conductor {
  readonly #send: (message: Outgoing) => void;
  #settings = loadSettings();
  readonly #desktop: Desktop;
  readonly #confirmations: Confirmations;
  readonly #typing: LiveTyping;
  readonly #tools: Toolbox;
  readonly #replies = new Replies();
  readonly #screens: ScreenReads;

  #claude: Claude | undefined;
  #apps: string[] = [];
  /** Handles one piece of speech after the other, however quickly they arrive. */
  #hearing: Promise<void> = Promise.resolve();
  #listening = false;
  #busy = false;
  #stopped = false;
  #contextTokens = 0;
  #lastActive = Date.now();
  #restarts = 0;
  /** The model or effort was changed while Claude was busy: a new conversation starts once it is done. */
  #changed = false;

  /** What was said since Claude was last idle, for judging what the user asked for. */
  #spoken: string[] = [];
  /** Done without Claude, who still has to hear about it. */
  #alreadyDone: string[] = [];
  #history: { request: string; reply: string }[] = [];
  #recap = "";

  constructor(send: (message: Outgoing) => void) {
    this.#send = send;
    this.#desktop = new Desktop(send);
    this.#screens = new ScreenReads(() => this.#desktop.run("begin"));
    this.#confirmations = new Confirmations(send);
    this.#typing = new LiveTyping(
      this.#desktop,
      () => !isTerminal(this.#desktop.last.bundle ?? ""),
      () => this.#send({ type: "status", state: "acting", label: "Typing" }),
    );
    this.#tools = new Toolbox({
      desktop: this.#desktop,
      confirmations: this.#confirmations,
      typing: this.#typing,
      spoken: () => this.#spoken.join(". "),
      automatic: () => this.#settings.mode === "automatic",
      acting: (label) => this.#send({ type: "status", state: "acting", label }),
      batchOf: (callId) => this.#replies.batchOf(callId),
      followed: (callId) => this.#replies.followed(callId),
    });
  }

  async start(): Promise<void> {
    this.#send({ type: "ready", choices: { models: MODELS, efforts: EFFORTS, defaults: DEFAULTS } });
    void this.#desktop.run("apps").then((result) => {
      if (Array.isArray(result["apps"])) this.#apps = result["apps"] as string[];
    });
    await this.#checkAccount();
  }

  receive(message: Incoming): void {
    switch (message.type) {
      case "listening":
        this.#listening = message.on;
        if (message.on) this.#getReady();
        else this.#settle();
        return;
      case "speech_paused":
        // While Claude works, its own actions keep the screen up to date.
        if (!this.#busy) this.#screens.paused();
        return;
      case "speech":
        this.#hearing = this.#hearing.then(() => this.#hear(message.text)).catch((error: unknown) => this.#problem(error));
        return;
      case "stop":
        this.#stop();
        return;
      case "result":
        this.#desktop.receive(message.id, message.result);
        return;
      case "answer":
        this.#confirmations.answer(message.id, message.allow);
        return;
      case "check_account":
        void this.#checkAccount();
        return;
      case "sign_in":
        void signIn(this.#settings).then(() => this.#checkAccount());
        return;
      case "settings":
        this.#reloadSettings();
        return;
    }
  }

  close(): void {
    this.#claude?.close();
  }

  async #checkAccount(): Promise<void> {
    const account = await readAccount(this.#settings);
    this.#send({ type: "account", ...account });
    if (account.signedIn && !this.#claude) this.#connect();
  }

  #reloadSettings(): void {
    const before = this.#settings;
    this.#settings = loadSettings();
    if (!changesConversation(before, this.#settings) || !this.#claude) return;
    this.#changed = true;
    if (!this.#busy) this.#startAfresh();
  }

  /** Continues in a new conversation, which is told in a few words what happened in this one. */
  #startAfresh(): void {
    this.#changed = false;
    const recent = this.#history.slice(-REMEMBERED_REQUESTS);
    this.#history = recent;
    this.#recap = recent.map(({ request, reply }) => `“${request}”${reply ? ` → ${reply}` : ""}`).join("; ");
    this.#replies.clear();
    this.#connect();
  }

  #connect(): void {
    this.#claude?.close();
    this.#desktop.memory.restart();
    this.#contextTokens = 0;
    this.#claude = new Claude(this.#settings, this.#tools.serve(), {
      toolOpened: (callId, name, batch, earlier) => {
        this.#replies.opened(callId, batch);
        if (name === "type_text") this.#typing.open(callId, earlier);
      },
      toolInput: (callId, fragment) => this.#typing.feed(callId, fragment),
      toolClosed: (callId) => this.#replies.closed(callId),
      finished: (reply, contextTokens) => this.#finished(reply, contextTokens),
      failed: (kind, text) => {
        if (kind === "signed_out") this.#send({ type: "account", signedIn: false, plan: "" });
        this.#send({ type: "problem", kind, message: text });
      },
      ended: () => {
        this.#claude = undefined;
        this.#busy = false;
        this.#settle();
        if (this.#restarts++ < 3) this.#connect();
      },
    });
  }

  /** Looks at the screen while the user is still speaking their first words. */
  #getReady(): void {
    if (!this.#claude) void this.#checkAccount();
    if (this.#busy) return;
    if (Date.now() - this.#lastActive > FORGET_AFTER && this.#history.length) {
      this.#history = [];
      this.#recap = "";
      this.#connect();
    }
    void this.#screens.start();
  }

  async #hear(speech: string): Promise<void> {
    this.#lastActive = Date.now();
    if (this.#confirmations.hear(speech)) return;
    if (!this.#claude) {
      this.#send({ type: "problem", kind: "signed_out", message: "Sign in to Claude to continue." });
      return;
    }
    const idle = !this.#busy;
    if (idle) this.#spoken = [];
    this.#spoken.push(speech);

    const reflex = idle ? reflexFor(speech, this.#apps) : undefined;
    if (reflex) {
      const { method, parameters, done } = reflex;
      this.#send({ type: "status", state: "acting", label: speech });
      const result = await this.#desktop.run(method, parameters);
      if (result.ok) {
        this.#alreadyDone.push(`“${speech}” (${done})`);
        this.#settle();
        return;
      }
      // Claude gets a chance to work out what went wrong.
    }

    this.#busy = true;
    this.#send({ type: "status", state: "thinking", label: "" });
    let message = speech;
    if (idle) {
      const now = await this.#screens.forRequest(this.#desktop.last, this.#desktop.lastAt);
      message += this.#situation(now);
    }
    this.#history.push({ request: speech, reply: "" });
    this.#claude.say(message);
  }

  #situation(now: CommandResult): string {
    let text = "";
    if (this.#recap) text += `\n\n(Earlier in this session: ${this.#recap})`;
    if (this.#settings.listening === "always_on")
      text += "\n\n(The microphone is always on, so this may be overheard rather than said to you: talk with someone else, a call, a video. If it is not meant for you, do nothing and reply “…”.)";
    if (this.#stopped) text += "\n\n(The user stopped what you were doing before. Do not continue it.)";
    if (this.#alreadyDone.length) text += `\n\n(Already done: ${this.#alreadyDone.join("; ")}.)`;
    if (now.user_app && now.user_app !== now.app) text += `\n\n(The user is in ${now.user_app}. You are working in ${now.app}.)`;
    if (now.screen) text += `\n\n<screen>\n${this.#desktop.memory.render(now.screen)}\n</screen>`;
    this.#recap = "";
    this.#stopped = false;
    this.#alreadyDone = [];
    return text;
  }

  #finished(reply: string, contextTokens: number): void {
    this.#contextTokens = contextTokens;
    this.#restarts = 0;
    this.#lastActive = Date.now();
    const last = this.#history.at(-1);
    if (last) last.reply = reply;
    if (reply && !/^[….\s]*$/.test(reply)) this.#send({ type: "say", text: reply });
    if (this.#claude?.hasUnsent) return;
    this.#busy = false;
    this.#settle();
    if (this.#changed || this.#contextTokens > LONG_CONVERSATION) this.#startAfresh();
  }

  /** Lets go of the target window once there is nothing left to do. */
  #settle(): void {
    if (this.#busy) return;
    this.#send({ type: "status", state: "idle", label: "" });
    if (!this.#listening) void this.#desktop.run("release");
  }

  #stop(): void {
    this.#tools.cancel();
    this.#typing.cancel();
    this.#confirmations.cancel();
    this.#stopped = this.#busy;
    this.#busy = false;
    void this.#claude?.interrupt();
    this.#settle();
    if (this.#changed) this.#startAfresh();
  }

  #problem(error: unknown): void {
    this.#busy = false;
    this.#send({ type: "problem", kind: "other", message: error instanceof Error ? error.message : String(error) });
    this.#settle();
  }
}
