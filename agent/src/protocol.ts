// What the Mac app and this process say to each other: one JSON object per line over standard input and output.

/** From the app. */
export type Incoming =
  | { type: "listening"; on: boolean }
  /** One instruction cut out of live speech, sent while the user may still be talking. */
  | { type: "speech"; text: string }
  /** The user has stopped talking for a moment, so an instruction is probably about to arrive. */
  | { type: "speech_paused" }
  /** The user wants everything to stop. The app has already halted the cursor and keyboard by itself. */
  | { type: "stop" }
  /** The outcome of a `do` command. */
  | { type: "result"; id: number; result: CommandResult }
  /** A button was clicked in answer to `confirm`. */
  | { type: "answer"; id: number; allow: boolean }
  | { type: "sign_in" }
  | { type: "check_account" }
  /** settings.json has changed. */
  | { type: "settings" };

/** To the app. */
export type Outgoing =
  /** `choices` is what the app offers in its settings, and what "Default" means. */
  | { type: "ready"; choices: Choices }
  | { type: "account"; signedIn: boolean; plan: string }
  /** Carry out a command. They run one at a time, in the order sent. */
  | { type: "do"; id: number; method: string; parameters: Record<string, unknown> }
  | { type: "status"; state: "idle" | "thinking" | "acting"; label: string }
  /** Something for the user to read, such as an answer to their question. */
  | { type: "say"; text: string }
  | { type: "confirm"; id: number; title: string; detail: string }
  | { type: "confirm_done"; id: number }
  | { type: "problem"; kind: ProblemKind; message: string };

export type ProblemKind = "signed_out" | "limit" | "offline" | "other";

export interface CommandResult {
  ok: boolean;
  error?: string;
  app?: string;
  bundle?: string;
  url?: string;
  screen?: string;
  user_app?: string;
  behind?: boolean;
  [extra: string]: unknown;
}

export interface Choices {
  models: readonly { id: string; name: string }[];
  efforts: readonly { id: string; name: string }[];
  defaults: { model: string; effort: string };
}
