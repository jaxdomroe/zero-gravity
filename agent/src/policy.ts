import type { ScreenElement } from "./screen.ts";

/** What has to be checked with the user before it is done. */
export interface Question {
  title: string;
  detail: string;
  /** Asked in automatic mode too: spending money, and what cannot be undone. */
  always?: boolean;
}

/** In automatic mode only the questions that are always asked remain. */
export const mustAsk = (question: Question, automatic: boolean): boolean => !automatic || question.always === true;

export interface Context {
  /** Everything the user said for the current request. */
  spoken: string;
  app: string;
  bundle: string;
  url: string;
}

interface Rule {
  /** What a button, menu item or link says when it does this. */
  label: RegExp;
  /** Words by which the user asks for it themselves. Without these, it always needs a yes. */
  asked?: RegExp;
  title: string;
  /** Asked in automatic mode too. */
  always?: boolean;
}

// Order matters: the strictest rule that fits decides.
const RULES: Rule[] = [
  {
    title: "Spend money?",
    always: true,
    label: /\b(buy|pay|purchase|place (your |my )?order|order now|complete (order|purchase)|confirm (order|payment|purchase|transfer)|send money|transfer|donate|place bid|bid now|book now|reserve now|start (free )?trial|upgrade (now|plan|to))\b/i,
  },
  {
    title: "Delete this for good?",
    always: true,
    label: /\b(empty (the )?(trash|bin)|delete (immediately|permanently|forever|account|all)|permanently delete|erase|format|factory reset|wipe|close account|deactivate|don[’']t save|discard changes)\b/i,
  },
  {
    title: "Delete this?",
    label: /\b(delete|remove|move to (trash|bin)|trash|discard|uninstall|unsubscribe|revoke|clear (all|history|data))\b/i,
    asked: /\b(delete|remove|trash|bin|discard|uninstall|unsubscribe|revoke|clear|get rid of|throw (it |that |this )?away)\b/i,
  },
  {
    title: "Send this?",
    label: /^(send|post|publish|tweet|reply|reply all|share|submit|comment|forward|send (now|message|email|anyway|invitation|reply|later)|post (now|comment|reply)|submit \w+|publish \w+)\b/i,
    // "Email Sam" asks for sending. "Write an email" and "the post" do not.
    asked: /(?<!\b(a|an|the|this|that|my|some|new|first|last|next) )\b(send|post|publish|share|submit|forward)\b|(^|[.,;]|\b(and|then|please|you|just|to))\s*(reply|respond|answer|comment|message|text|email|e-mail|tell|invite|tweet)\b/i,
  },
  {
    title: "Give this permission?",
    label: /^(allow|authori[sz]e|grant access|always allow|trust|install|open anyway|accept (and|&) (install|continue))\b/i,
    asked: /\b(allow|authori[sz]e|grant|trust|install|accept)\b/i,
  },
  {
    title: "Sign out?",
    label: /\b(sign out|log out|log off|shut down|restart|turn off)\b/i,
    asked: /\b(sign|log|shut|restart|turn off|reboot)\b/i,
  },
];

const MESSENGERS =
  /MobileSMS|Messages|WhatsApp|slack|Discord|telegram|signal|teams|messenger|com\.apple\.mail|Outlook/i;
const MESSAGE_SITES =
  /\/\/(mail\.google|web\.whatsapp|(www\.)?messenger|(www\.)?facebook|(www\.)?instagram|x|twitter|(www\.)?linkedin|discord|app\.slack|[\w-]+\.slack|teams\.(microsoft|live)|outlook\.(live|office)|web\.telegram|messages\.google)\.com?\b/i;
const TERMINALS = /com\.apple\.Terminal|iterm2|warp|ghostty|kitty|alacritty|wezterm|hyper/i;

export const isTerminal = (bundle: string): boolean => TERMINALS.test(bundle);

const isMessenger = (context: Context): boolean => MESSENGERS.test(context.bundle) || MESSAGE_SITES.test(context.url);

const NEGATED = /\b(don[’']?t|do not|never|without|not yet)\b[^.,;!?]*/gi;

/** "Don't send it yet" mentions sending, but is the opposite of asking for it. */
function asksFor(words: RegExp, spoken: string): boolean {
  if ((spoken.match(NEGATED) ?? []).some((part) => words.test(part.replace(/^\S+( not| yet)?\s*/i, "")))) return false;
  return words.test(spoken);
}

function judge(label: string, where: string, context: Context): Question | undefined {
  for (const rule of RULES) {
    if (!rule.label.test(label)) continue;
    if (rule.asked && asksFor(rule.asked, context.spoken)) continue;
    return { title: rule.title, detail: where, ...(rule.always && { always: true }) };
  }
  return undefined;
}

export function checkClick(target: string, element: ScreenElement | undefined, context: Context): Question | undefined {
  // Text fields and tabs do nothing by being clicked, whatever they are called.
  if (element && /^(field|text area|search field|combo box|tab|heading)$/.test(element.role)) return undefined;
  // What the screen says counts for more than what Claude believes it is clicking.
  const label = element?.label || target;
  return judge(label, `Click “${label}” in ${context.app}`, context);
}

export function checkMenu(path: string, context: Context): Question | undefined {
  const item = path.split(">").at(-1)?.trim() ?? path;
  return judge(item, `Choose “${path}” in ${context.app}`, context);
}

/** Pressing Return after typing, which sends the message in a chat and runs the command in a terminal. */
export function checkSubmit(text: string, context: Context): Question | undefined {
  if (isTerminal(context.bundle)) return checkShell(text);
  if (!isMessenger(context)) return undefined;
  return judge("Send", `Send “${shorten(text)}” in ${context.app}`, context);
}

export function checkKeys(keys: string, context: Context): Question | undefined {
  const shortcut = keys.toLowerCase().replace(/\s/g, "").replace("command", "cmd");
  if (/^(cmd\+)?(enter|return)$/.test(shortcut)) return checkSubmit("the message", context);
  if (/cmd\+(shift\+|opt\+|alt\+)+(delete|backspace)/.test(shortcut)) return judge("Empty Trash", `Press ${keys} in ${context.app}`, context);
  if (/cmd\+(delete|backspace)/.test(shortcut) && /finder|photos/i.test(context.bundle))
    return judge("Move to Trash", `Press ${keys} in ${context.app}`, context);
  return undefined;
}

// Commands that only look at things. Anything else is shown to the user first.
const HARMLESS = new Set(["ls", "pwd", "date", "cal", "df", "du", "sw_vers", "uptime", "whoami", "which", "stat", "wc", "mdfind", "mdls", "ps", "head", "tail", "cat", "file", "networksetup -getairportnetwork", "pmset -g", "system_profiler"]);
const SECRETS = /\.ssh|\.env|keychain|credential|\.aws|\.netrc|\.claude|\.gnupg|password|token|secret|Cookies/i;
/** Commands that can destroy or give away something for good. They are asked about in automatic mode too. */
const DESTRUCTIVE =
  /(^|[;&|(`\n]\s*|\b(sudo|xargs|exec|env|nohup|time)\s+)(\S*\/)?(rm|rmdir|srm|shred|dd|mkfs\S*|newfs\S*|diskutil|fdisk|kill|killall|pkill|shutdown|reboot|halt|launchctl|chmod|chown|truncate|tmutil|csrutil|nvram|security|sudo|mv|scp|rsync|curl|wget|ssh|osascript|trash)\b|\bdefaults\s+(delete|write)\b|\bgit\s+(push|reset|clean|checkout|restore|branch\s+-D)\b|\bfind\b.*\s-(delete|exec)\b|>(?!&|\s*\/dev\/null)/;
const VOLUME = /^osascript -e (['"])set volume( output volume \d{1,3}| output muted (true|false)| with output muted| without output muted| \d)\1$/;

export function checkShell(command: string): Question | undefined {
  const line = command.trim();
  if (VOLUME.test(line)) return undefined;
  const words = line.split(/\s+/);
  const known = HARMLESS.has(words[0] ?? "") || HARMLESS.has(words.slice(0, 2).join(" "));
  if (known && !/[;&|<>`$(){}\n\\]/.test(line) && !SECRETS.test(line)) return undefined;
  return { title: "Run this command?", detail: shorten(line, 400), ...((DESTRUCTIVE.test(line) || SECRETS.test(line)) && { always: true }) };
}

function shorten(text: string, limit = 120): string {
  const plain = text.replace(/\s+/g, " ").trim();
  return plain.length > limit ? `${plain.slice(0, limit)}…` : plain;
}
