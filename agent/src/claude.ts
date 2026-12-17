import { query, type McpSdkServerConfigWithInstance, type Query, type SDKUserMessage } from "@anthropic-ai/claude-agent-sdk";
import { claudeEnvironment, claudeProgram } from "./account.ts";
import { SYSTEM_PROMPT } from "./prompt.ts";
import type { ProblemKind } from "./protocol.ts";
import type { Settings } from "./settings.ts";

export interface ClaudeEvents {
  /** A tool call has started to arrive. `earlier` are the calls before it in the same reply. */
  toolOpened(callId: string, name: string, batch: number, earlier: string[]): void;
  toolInput(callId: string, fragment: string): void;
  /** All of a tool call's arguments have arrived. */
  toolClosed(callId: string): void;
  /** Claude has nothing left to do. */
  finished(reply: string, contextTokens: number): void;
  failed(kind: ProblemKind, message: string): void;
  /** The program behind this conversation has ended by itself. */
  ended(): void;
}

/**
 * One running conversation with Claude. Nothing about it is written to disk.
 *
 * Messages can be added at any time. Claude sees them at its next step, without starting over.
 */
export class Claude {
  readonly #inbox: string[] = [];
  readonly #events: ClaudeEvents;
  #query: Query;
  #wake: (() => void) | undefined;
  #closed = false;

  constructor(settings: Settings, tools: McpSdkServerConfigWithInstance, events: ClaudeEvents) {
    this.#events = events;
    this.#query = query({
      prompt: this.#messages(),
      options: {
        model: settings.model,
        effort: settings.effort,
        systemPrompt: SYSTEM_PROMPT,
        // Only our own tools: none of Claude Code's, and none of the user's plugins, hooks or connectors.
        tools: [],
        mcpServers: { mac: tools },
        strictMcpConfig: true,
        settingSources: [],
        allowedTools: ["mcp__mac__*"],
        permissionMode: "dontAsk",
        persistSession: false,
        includePartialMessages: true,
        pathToClaudeCodeExecutable: claudeProgram(),
        env: claudeEnvironment(settings),
      },
    });
    void this.#listen();
  }

  say(text: string): void {
    this.#inbox.push(text);
    this.#wake?.();
  }

  /** True if there are messages that Claude has not been given yet. */
  get hasUnsent(): boolean {
    return this.#inbox.length > 0;
  }

  async interrupt(): Promise<void> {
    this.#inbox.length = 0;
    await this.#query.interrupt().catch(() => undefined);
  }

  close(): void {
    this.#closed = true;
    this.#wake?.();
    this.#query.close();
  }

  async *#messages(): AsyncGenerator<SDKUserMessage> {
    while (!this.#closed) {
      const text = this.#inbox.shift();
      if (text === undefined) {
        await new Promise<void>((resolve) => (this.#wake = resolve));
        continue;
      }
      yield { type: "user", message: { role: "user", content: text }, parent_tool_use_id: null, priority: "next" };
    }
  }

  async #listen(): Promise<void> {
    let batch = 0;
    let contextTokens = 0;
    let calls: string[] = [];
    const blocks = new Map<number, string>();
    let reported = false;
    try {
      for await (const message of this.#query) {
        if (this.#closed) return;
        if (message.type === "stream_event") {
          const event = message.event;
          if (event.type === "message_start") {
            batch++;
            calls = [];
            blocks.clear();
            const { input_tokens, cache_read_input_tokens, cache_creation_input_tokens } = event.message.usage;
            contextTokens = input_tokens + (cache_read_input_tokens ?? 0) + (cache_creation_input_tokens ?? 0);
          } else if (event.type === "content_block_start" && event.content_block.type === "tool_use") {
            const { id, name } = event.content_block;
            blocks.set(event.index, id);
            this.#events.toolOpened(id, name.replace("mcp__mac__", ""), batch, [...calls]);
            calls.push(id);
          } else if (event.type === "content_block_delta" && event.delta.type === "input_json_delta") {
            const id = blocks.get(event.index);
            if (id) this.#events.toolInput(id, event.delta.partial_json);
          } else if (event.type === "content_block_stop") {
            const id = blocks.get(event.index);
            if (id) this.#events.toolClosed(id);
          }
        } else if (message.type === "assistant" && message.error) {
          const text = message.message.content.map((block) => (block.type === "text" ? block.text : "")).join(" ").trim();
          reported = true;
          this.#events.failed(...explain(message.error, text));
        } else if (message.type === "result") {
          const reply = message.subtype === "success" && !message.is_error && !reported ? message.result : "";
          reported = false;
          this.#events.finished(reply.trim(), contextTokens);
        }
      }
    } catch (error) {
      if (!this.#closed) this.#events.failed("other", error instanceof Error ? error.message : String(error));
    }
    if (!this.#closed) this.#events.ended();
  }
}

function explain(error: string, text: string): [ProblemKind, string] {
  switch (error) {
    case "authentication_failed":
    case "oauth_org_not_allowed":
      return ["signed_out", "Sign in to Claude to continue."];
    case "rate_limit":
    case "billing_error":
      return ["limit", text || "Your Claude plan has reached its usage limit."];
    case "server_error":
    case "overloaded":
      return ["offline", "Claude is not reachable right now. Try again in a moment."];
    default:
      return ["other", text || "Claude could not answer."];
  }
}
