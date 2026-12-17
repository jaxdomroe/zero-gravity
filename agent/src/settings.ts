import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { z } from "zod";

/** The models offered in the app. Any other model name in settings.json works too. */
export const MODELS = [
  { id: "claude-fable-5-2", name: "Fable 5.2" },
  { id: "claude-opus-5-5", name: "Opus 5.5" },
  { id: "claude-sonnet-5-5", name: "Sonnet 5.5" },
  { id: "claude-haiku-5-5", name: "Haiku 5.5" },
] as const;

export const EFFORTS = [
  { id: "low", name: "Low" },
  { id: "medium", name: "Medium" },
  { id: "high", name: "High" },
  { id: "xhigh", name: "Extra high" },
  { id: "max", name: "Max" },
] as const;

type Effort = (typeof EFFORTS)[number]["id"];
const effortIds = EFFORTS.map(({ id }) => id) as [Effort, ...Effort[]];

/** What is used when settings.json does not say. The app shows these as "Default". */
export const DEFAULTS = { model: "claude-sonnet-5-5", effort: "low" } as const satisfies { model: string; effort: Effort };

// The app keeps its own settings in the same file: see native/src/app/settings.hpp.
const Settings = z.object({
  /** Which Claude model decides what to do. */
  model: z.string().default(DEFAULTS.model),
  /** How much it may think before acting. Lower is faster. */
  effort: z.enum(effortIds).default(DEFAULTS.effort),
  /** "plan" uses the Claude subscription signed in to on this Mac. "api" uses ANTHROPIC_API_KEY instead. */
  billing: z.enum(["plan", "api"]).default("plan"),
  /** "manual" asks before sending, deleting, installing and the like. "automatic" only asks before spending money and deleting for good. */
  mode: z.enum(["manual", "automatic"]).default("manual"),
  /** How the user starts talking. With "always_on" everything the microphone hears arrives as speech. */
  listening: z.enum(["push_to_talk", "wake_phrase", "always_on"]).default("push_to_talk"),
});
export type Settings = z.infer<typeof Settings>;

export const SETTINGS_FILE = join(homedir(), "Library/Application Support/Zero Gravity/settings.json");

/** Reads the user's settings. A missing or broken file means the defaults, and so does a broken value on its own. */
export function loadSettings(file = SETTINGS_FILE): Settings {
  let saved: Record<string, unknown> = {};
  try {
    const parsed: unknown = JSON.parse(readFileSync(file, "utf8"));
    if (parsed && typeof parsed === "object") saved = parsed as Record<string, unknown>;
  } catch {
    return Settings.parse({});
  }
  const settings = Settings.safeParse(saved);
  if (settings.success) return settings.data;
  // One value that cannot be used should not undo all the others.
  const usable = Object.fromEntries(Object.entries(saved).filter(([key, value]) => Settings.shape[key as keyof typeof Settings.shape]?.safeParse(value).success ?? true));
  return Settings.parse(usable);
}

/** True if a new conversation is needed for the change to take effect. */
export function changesConversation(before: Settings, after: Settings): boolean {
  return before.model !== after.model || before.effort !== after.effort || before.billing !== after.billing;
}
