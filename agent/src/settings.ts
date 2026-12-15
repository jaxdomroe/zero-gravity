import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { z } from "zod";

// The app keeps its own settings in the same file: `wakePhrase`, see native/src/app/settings.hpp.
const Settings = z.object({
  /** Which Claude model decides what to do. */
  model: z.string().default("claude-sonnet-5-5"),
  /** How much it may think before acting. Lower is faster. */
  effort: z.enum(["low", "medium", "high"]).default("low"),
  /** "plan" uses the Claude subscription signed in to on this Mac. "api" uses ANTHROPIC_API_KEY instead. */
  billing: z.enum(["plan", "api"]).default("plan"),
});
export type Settings = z.infer<typeof Settings>;

export const SETTINGS_FILE = join(homedir(), "Library/Application Support/Zero Gravity/settings.json");

/** Reads the user's settings. A missing or broken file means the defaults. */
export function loadSettings(file = SETTINGS_FILE): Settings {
  try {
    return Settings.parse(JSON.parse(readFileSync(file, "utf8")));
  } catch {
    return Settings.parse({});
  }
}
