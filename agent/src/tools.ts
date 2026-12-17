import { execFile } from "node:child_process";
import { createSdkMcpServer, tool, type McpSdkServerConfigWithInstance } from "@anthropic-ai/claude-agent-sdk";
import { z } from "zod";
import type { Confirmations } from "./confirm.ts";
import type { Desktop } from "./desktop.ts";
import type { LiveTyping } from "./live-typing.ts";
import { checkClick, checkKeys, checkMenu, checkShell, checkSubmit, mustAsk, type Context, type Question } from "./policy.ts";
import type { CommandResult } from "./protocol.ts";

type Content = { type: "text"; text: string } | { type: "image"; data: string; mimeType: string };
interface Reply {
  [extra: string]: unknown;
  content: Content[];
  isError?: boolean;
}

export interface Tooling {
  desktop: Desktop;
  confirmations: Confirmations;
  typing: LiveTyping;
  /** What the user said for the current request. */
  spoken: () => string;
  /** True in automatic mode, where only some things are checked with the user. */
  automatic: () => boolean;
  /** Tells the user what is being done. */
  acting: (label: string) => void;
  /** Which of Claude's replies a call belongs to. */
  batchOf: (callId: string) => number;
  /** True if a later call of the same reply has already arrived in full. */
  followed: (callId: string) => boolean;
}

/** Extra parameters for a command whose answer may leave out the screen. */
type Quiet = { screen?: false };

/** The tools Claude works with. Calls are carried out strictly one after the other, in the order they were made. */
export class Toolbox {
  readonly #with: Tooling;
  #queue: Promise<unknown> = Promise.resolve();
  #failedBatch = -1;
  /** The last reply in which a call answered without the screen. */
  #quietBatch = -1;
  #generation = 0;

  constructor(tooling: Tooling) {
    this.#with = tooling;
  }

  /** A server can only serve one conversation, so each gets its own. */
  serve(): McpSdkServerConfigWithInstance {
    return createSdkMcpServer({ name: "mac", version: "1.0.0", alwaysLoad: true, tools: this.tools() });
  }

  /** Drops everything that has not started yet. */
  cancel(): void {
    this.#generation++;
  }

  #context(): Context {
    const { app = "this app", bundle = "", url = "" } = this.#with.desktop.last;
    return { spoken: this.#with.spoken(), app, bundle, url };
  }

  /**
   * Runs one call when its turn comes, unless an earlier one in the same reply went wrong.
   *
   * When another call of the same reply is already waiting, `work` gets `{ screen: false }` to pass on: Claude
   * planned that call without looking at the screen in between, so reading it would only cost time and words. The
   * last call of a reply, and any call that is not certain to be followed, answers with the screen as always.
   */
  #inTurn(extra: unknown, label: string, work: (callId: string, quiet: Quiet) => Promise<CommandResult | Reply>): Promise<Reply> {
    const meta = (extra as { _meta?: Record<string, unknown> } | undefined)?._meta;
    const callId = String(meta?.["claudecode/toolUseId"] ?? "");
    const generation = this.#generation;
    const turn = this.#queue.then(async (): Promise<Reply> => {
      const batch = this.#with.batchOf(callId);
      if (generation !== this.#generation) return problem("Stopped by the user.");
      if (batch >= 0 && batch === this.#failedBatch) {
        this.#with.typing.failed(callId);
        return problem("Not done, because the step before it failed.");
      }
      this.#with.acting(label);
      const quiet = batch >= 0 && this.#with.followed(callId);
      if (quiet) this.#quietBatch = batch;
      const outcome = await work(callId, quiet ? { screen: false } : {});
      let reply = "content" in outcome ? (outcome as Reply) : this.#present(outcome as CommandResult);
      // After a call that left the screen out, a failure has to show what is there now: the rest of the reply is
      // skipped, and Claude decides what to do next from this.
      if (reply.isError && batch >= 0 && batch === this.#quietBatch && generation === this.#generation && !("screen" in outcome && outcome.screen))
        reply = await this.#withScreen(reply);
      if (reply.isError) {
        this.#failedBatch = batch;
        this.#with.typing.failed(callId);
      } else this.#with.typing.finished(callId);
      return reply;
    });
    this.#queue = turn.catch(() => undefined);
    return turn;
  }

  #present(result: CommandResult): Reply {
    const parts: string[] = [];
    if (!result.ok) parts.push(result.error ?? "That did not work.");
    if (typeof result["copied"] === "string") parts.push(`Copied: ${clip(result["copied"], 1500)}`);
    if (typeof result["matches"] === "string") parts.push(result["matches"] || "Nothing matches.");
    if (typeof result["text"] === "string") parts.push(`<text>\n${clip(result["text"], 24_000)}\n</text>`);
    if (Array.isArray(result["apps"])) parts.push(result["apps"].join(", "));
    if (typeof result["displays"] === "string") parts.push(result["displays"]);
    if (result.screen) parts.push(`<screen>\n${this.#with.desktop.memory.render(result.screen)}\n</screen>`);
    const content: Content[] = [{ type: "text", text: parts.join("\n") || "Done." }];
    if (typeof result["image"] === "string") {
      content[0] = { type: "text", text: `${result["width"]} × ${result["height"]} pixels.` };
      content.push({ type: "image", data: result["image"], mimeType: "image/jpeg" });
    }
    return result.ok ? { content } : { content, isError: true };
  }

  async #withScreen(reply: Reply): Promise<Reply> {
    const now = await this.#with.desktop.run("screen");
    if (!now.screen) return reply;
    const screen = `<screen>\n${this.#with.desktop.memory.render(now.screen)}\n</screen>`;
    return { ...reply, content: [...reply.content, { type: "text", text: screen }] };
  }

  async #allowed(question: Question | undefined, aboutWindow = true): Promise<Reply | undefined> {
    if (!question || !mustAsk(question, this.#with.automatic())) return undefined;
    // Nobody can say yes to something they cannot see.
    if (aboutWindow) await this.#with.desktop.run("show");
    const answer = await this.#with.confirmations.ask(question);
    if (answer === true) return undefined;
    if (answer === "silence") return problem("The user was asked whether this is all right and did not answer, so it was not done. Say so, and leave it.");
    return problem("The user said no to this. Leave it, and do not try another way.");
  }

  /** The tools themselves. Public for tests. */
  tools() {
    const { desktop, typing } = this.#with;
    const id = z.number().int().describe("Element number from the screen");
    const realPointer = z.boolean().optional().describe("Only as a second attempt: borrow the user's own mouse pointer for a moment");

    return [
      tool("open_app", "Open an app or switch to it. This becomes the app you work in.", { name: z.string() }, ({ name }, extra) =>
        this.#inTurn(extra, `Opening ${name}`, (_, quiet) => desktop.run("open_app", { name, ...quiet }))),

      tool("open_url", "Open a web address in a new browser tab.", { url: z.string().describe("For a search, use the site's search address, such as https://www.google.com/search?q=…") }, ({ url }, extra) =>
        this.#inTurn(extra, `Going to ${hostOf(url)}`, (_, quiet) => desktop.run("open_url", { url, ...quiet }))),

      tool("click", "Click an element.", {
        target: z.string().describe("What you are clicking, in a few words"),
        id: id.optional(),
        x: z.number().optional().describe("Pixels in the last screenshot, only when there is no element number"),
        y: z.number().optional(),
        button: z.enum(["left", "right"]).optional(),
        count: z.number().int().min(1).max(3).optional().describe("2 for a double click"),
        use_real_pointer: realPointer,
      }, ({ target, ...where }, extra) =>
        this.#inTurn(extra, `Clicking ${target}`, async (_, quiet) => {
          const element = where.id === undefined ? undefined : desktop.memory.element(where.id);
          return (await this.#allowed(checkClick(target, element, this.#context()))) ?? desktop.run("click", { ...where, ...quiet });
        })),

      tool("type_text", "Type text. It appears on screen while you write it.", {
        into: z.number().int().describe("Number of the field to type into, or 0 for where the keyboard focus already is"),
        replace: z.boolean().describe("true to replace what is in the field, false to add to it"),
        text: z.string(),
        submit: z.boolean().optional().describe("Press Return afterwards, to search, send or confirm"),
      }, ({ into, replace, text, submit }, extra) =>
        this.#inTurn(extra, "Typing", async (callId, quiet) => {
          const typed = await typing.complete(callId, { into, replace, text });
          if (!typed.ok || !submit) return typed;
          return (await this.#allowed(checkSubmit(text, this.#context()))) ?? desktop.run("type_end", { submit: true, ...quiet });
        })),

      tool("press", "Press a key or shortcut, such as enter, escape, tab, down, cmd+t or cmd+shift+n.", {
        keys: z.string(),
        repeat: z.number().int().min(1).max(100).optional(),
        system: z.boolean().optional().describe("For shortcuts that belong to macOS rather than the app, such as cmd+space"),
      }, ({ keys, ...options }, extra) =>
        this.#inTurn(extra, `Pressing ${keys}`, async (_, quiet) =>
          (await this.#allowed(checkKeys(keys, this.#context()))) ?? desktop.run("press", { keys, ...options, ...quiet }))),

      tool("scroll", "Scroll the window, or the area around an element.", {
        direction: z.enum(["up", "down", "left", "right"]),
        amount: z.enum(["little", "page", "end"]).describe("end goes all the way"),
        id: id.optional(),
      }, (where, extra) => this.#inTurn(extra, `Scrolling ${where.direction}`, (_, quiet) => desktop.run("scroll", { ...where, ...quiet }))),

      tool("copy", "Put text on the clipboard: everything inside an element, such as a page section, or text you give.", {
        id: id.optional(),
        text: z.string().optional(),
      }, (what, extra) => this.#inTurn(extra, "Copying", () => desktop.run("copy", what))),

      tool("look", "See the current screen. Only needed when something may have changed by itself.", {}, (_, extra) =>
        this.#inTurn(extra, "Looking", () => desktop.run("screen"))),

      tool("find", "Search the whole window for an element by its text, including what is scrolled out of view.", { query: z.string() }, ({ query }, extra) =>
        this.#inTurn(extra, `Looking for ${query}`, () => desktop.run("find", { query }))),

      tool("read", "Read all the text inside an element, or the whole page or document with id 0.", { id }, ({ id: element }, extra) =>
        this.#inTurn(extra, "Reading", () => desktop.run("read_text", { id: element }))),

      tool("screenshot", "Take a picture of the window you work in, or of one whole display. Only one display at a time.", {
        whole_screen: z.boolean().optional().describe("The whole display your window is on"),
        display: z.number().int().min(1).optional().describe("Number from displays, for a picture of that whole display instead"),
      }, (options, extra) =>
        this.#inTurn(extra, "Looking", () => desktop.run("screenshot", options))),

      tool("menu", "Choose a command from the app's menu bar.", { path: z.string().describe("Such as: File > Export as PDF…") }, ({ path }, extra) =>
        this.#inTurn(extra, `Choosing ${path}`, async (_, quiet) =>
          (await this.#allowed(checkMenu(path, this.#context()))) ?? desktop.run("menu", { path, ...quiet }))),

      tool("window", "Arrange the window you work in: fill a half of its display or all of it, or move it to another display. To arrange another app's window, open_app it first. The window stays where you put it.", {
        action: z.enum(["left", "right", "top", "bottom", "maximize", "center", "minimize", "fullscreen", "close", "bring_to_front"])
          .describe("left, right, top and bottom fill that half of the display. center keeps the window's size. bring_to_front also moves the user's own keyboard to it"),
        display: z.number().int().min(1).optional().describe("Number from displays: do it on that display, moving the window there"),
      }, ({ action, display }, extra) =>
        this.#inTurn(extra, display ? `Moving the window to display ${display}` : "Arranging the window", (_, quiet) =>
          desktop.run("window", { action, ...(display && { display }), ...quiet }))),

      tool("displays", "List the displays by number: name, size, whether it is the Mac's built-in screen, where it is, and which apps are on it. Text only, no pictures.", {}, (_, extra) =>
        this.#inTurn(extra, "Looking at the displays", () => desktop.run("displays"))),

      tool("drag", "Drag from one place to another. Each is an element number, or x and y in the last screenshot.", {
        from: z.object({ id: id.optional(), x: z.number().optional(), y: z.number().optional() }),
        to: z.object({ id: id.optional(), x: z.number().optional(), y: z.number().optional() }),
        use_real_pointer: realPointer,
      }, (path, extra) =>
        this.#inTurn(extra, "Dragging", async (_, quiet) => {
          const onto = path.to.id === undefined ? undefined : desktop.memory.element(path.to.id);
          const question = /^(trash|bin)\b/i.test(onto?.label ?? "") ? checkMenu("Move to Trash", this.#context()) : undefined;
          return (await this.#allowed(question)) ?? desktop.run("drag", { ...path, ...quiet });
        })),

      tool("wait", "Wait for text to appear, or just for a while.", { text: z.string().optional(), seconds: z.number().min(0.1).max(30) }, (options, extra) =>
        this.#inTurn(extra, "Waiting", (_, quiet) => desktop.run("wait_for", { ...options, ...quiet }))),

      tool("clipboard", "Read what is on the clipboard.", {}, (_, extra) => this.#inTurn(extra, "Reading the clipboard", () => desktop.run("clipboard"))),

      tool("list_apps", "List every installed app. Only needed when open_app cannot find one.", {}, (_, extra) =>
        this.#inTurn(extra, "Looking for the app", () => desktop.run("apps"))),

      tool("shell", "Run a Terminal command (zsh). For what has no better tool, such as the volume (osascript -e 'set volume output volume 40'), files in bulk or system information. Anything that changes something is shown to the user first.", { command: z.string() }, ({ command }, extra) =>
        this.#inTurn(extra, "Running a command", async () => (await this.#allowed(checkShell(command), false)) ?? runShell(command))),
    ];
  }
}

const problem = (text: string): Reply => ({ content: [{ type: "text", text }], isError: true });

const clip = (text: string, limit: number): string => (text.length > limit ? `${text.slice(0, limit)}\n… (cut off)` : text);

function hostOf(url: string): string {
  try {
    return new URL(url.includes("://") ? url : `https://${url}`).hostname.replace(/^www\./, "");
  } catch {
    return url;
  }
}

function runShell(command: string): Promise<Reply> {
  return new Promise((resolve) => {
    execFile("/bin/zsh", ["-c", command], { timeout: 60_000, maxBuffer: 4_000_000 }, (error, stdout, stderr) => {
      const output = clip([stdout, stderr].filter(Boolean).join("\n").trim(), 8000) || "(no output)";
      resolve(error ? problem(`${output}\nFailed: ${error.killed ? "it took longer than a minute" : `exit code ${error.code}`}`) : { content: [{ type: "text", text: output }] });
    });
  });
}
