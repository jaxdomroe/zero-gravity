/** Something simple enough to do at once, without asking Claude what was meant. */
export interface Reflex {
  method: string;
  parameters: Record<string, unknown>;
  /** What was done, for Claude's benefit. */
  done: string;
}

const SITES: Record<string, string> = {
  youtube: "youtube.com",
  google: "google.com",
  gmail: "mail.google.com",
  wikipedia: "wikipedia.org",
  reddit: "reddit.com",
  amazon: "amazon.com",
  netflix: "netflix.com",
  github: "github.com",
  twitter: "x.com",
  facebook: "facebook.com",
  instagram: "instagram.com",
  linkedin: "linkedin.com",
  chatgpt: "chatgpt.com",
  "google maps": "maps.google.com",
  "google docs": "docs.google.com",
  "google drive": "drive.google.com",
};

const NICKNAMES: Record<string, string> = {
  chrome: "Google Chrome",
  "vs code": "Visual Studio Code",
  word: "Microsoft Word",
  excel: "Microsoft Excel",
  powerpoint: "Microsoft PowerPoint",
  settings: "System Settings",
  "system preferences": "System Settings",
};

const normal = (text: string): string =>
  text
    .toLowerCase()
    .replace(/\b(please|can you|could you|just|now|for me)\b/g, " ")
    .replace(/[,!?]/g, " ")
    .replace(/\s+/g, " ")
    .trim()
    .replace(/\.$/, "");

/**
 * Recognises an instruction that can only mean one thing. Anything with the slightest doubt returns nothing and is
 * left to Claude.
 */
export function reflexFor(speech: string, apps: readonly string[]): Reflex | undefined {
  const said = normal(speech);

  const scroll = /^scroll( all the way| right)? (down|up)( all the way| to the (?:bottom|top|end)| a (?:little|bit|little bit))?$/.exec(said);
  if (scroll) {
    const direction = scroll[2] as string;
    const extent = `${scroll[1] ?? ""}${scroll[3] ?? ""}`;
    const amount = /little|bit/.test(extent) ? "little" : /all the way|to the/.test(extent) ? "end" : "page";
    return { method: "scroll", parameters: { direction, amount }, done: `scrolled ${direction} (${amount})` };
  }
  const end = /^(?:scroll|go) to the (top|bottom)(?: of the page)?$/.exec(said);
  if (end) {
    const direction = end[1] === "top" ? "up" : "down";
    return { method: "scroll", parameters: { direction, amount: "end" }, done: `scrolled to the ${end[1]}` };
  }

  const visit = /^(?:go to|open|visit|navigate to|pull up|bring up) (.+)$/.exec(said);
  if (!visit) return undefined;
  const target = (visit[1] as string).replace(/^(the|my) /, "").replace(/ (app|website|site)$/, "");

  const address = target.replace(/ dot /g, ".").replace(/^(https?:\/\/)?(www\.)?/, "");
  if (/^[a-z0-9-]+(\.[a-z0-9-]+)*\.(com|org|net|edu|gov|io|dev|ai|app|co|uk|co\.uk|ca|de|fr|tv|me)(\/[\w\-/.]*)?$/.test(address))
    return { method: "open_url", parameters: { url: `https://${address}` }, done: `opened https://${address}` };

  // Where an app and a website share a name, the verb decides: "open Spotify" but "go to YouTube".
  const wanted = (NICKNAMES[target] ?? target).toLowerCase();
  const app = said.startsWith("go to ") && SITES[target] ? undefined : apps.find((name) => name.toLowerCase() === wanted);
  if (app) return { method: "open_app", parameters: { name: app }, done: `opened ${app}` };
  const site = SITES[target];
  if (site) return { method: "open_url", parameters: { url: `https://${site}` }, done: `opened https://${site}` };
  return undefined;
}

/** Understands the answer to a yes/no question, or returns nothing if it is about something else. */
export function answerIn(speech: string): boolean | undefined {
  const said = normal(speech).replace(/\./g, " ").replace(/\s+/g, " ").trim();
  if (/^(no|nope|nah|no no|don[’']?t|do not|cancel|stop|never ?mind|wait)\b/.test(said)) return false;
  if (/^(yes|yeah|yep|yup|sure|ok|okay|go ahead|do it|confirm|correct|send it|absolutely|of course)( (yes|please|do it|go ahead|send it|that[’']?s fine))*$/.test(said)) return true;
  return undefined;
}
