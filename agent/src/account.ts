import { execFile, spawn } from "node:child_process";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";
import type { Settings } from "./settings.ts";

/** The unmodified Claude Code program that comes with the Agent SDK. The app bundle says where its copy is. */
export function claudeProgram(): string {
  const bundled = process.env["ZERO_GRAVITY_CLAUDE"];
  if (bundled) return bundled;
  const sdk = createRequire(import.meta.url).resolve("@anthropic-ai/claude-agent-sdk");
  return join(dirname(createRequire(sdk).resolve("@anthropic-ai/claude-agent-sdk-darwin-arm64/package.json")), "claude");
}

/**
 * Claude Code only gets the basics. In particular an API key in the user's shell must not silently replace their
 * plan, and nothing about this session is kept or reported beyond what is needed to answer.
 */
export function claudeEnvironment(settings: Settings): Record<string, string> {
  const environment: Record<string, string> = {
    CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: "1",
    // Hands over tool arguments while they are being written. Without it typing starts about a second later.
    CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING: "1",
    ENABLE_CLAUDEAI_MCP_SERVERS: "false",
  };
  const allowed = ["HOME", "PATH", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY", "NODE_EXTRA_CA_CERTS"];
  if (settings.billing === "api") allowed.push("ANTHROPIC_API_KEY");
  for (const name of allowed) {
    const value = process.env[name];
    if (value) environment[name] = value;
  }
  return environment;
}

export interface Account {
  signedIn: boolean;
  plan: string;
}

export function readAccount(settings: Settings): Promise<Account> {
  if (settings.billing === "api") return Promise.resolve({ signedIn: Boolean(process.env["ANTHROPIC_API_KEY"]), plan: "API key" });
  return new Promise((resolve) => {
    execFile(claudeProgram(), ["auth", "status"], { env: claudeEnvironment(settings), timeout: 15_000 }, (_error, output) => {
      try {
        const status = JSON.parse(output) as { loggedIn?: boolean; subscriptionType?: string };
        resolve({ signedIn: status.loggedIn === true, plan: status.subscriptionType ?? "" });
      } catch {
        resolve({ signedIn: false, plan: "" });
      }
    });
  });
}

/** Opens Claude's own sign-in page in the browser and waits until the user is done. */
export function signIn(settings: Settings): Promise<void> {
  return new Promise((resolve) => {
    const child = spawn(claudeProgram(), ["auth", "login"], { env: claudeEnvironment(settings), stdio: "ignore" });
    child.on("exit", () => resolve());
    child.on("error", () => resolve());
  });
}
