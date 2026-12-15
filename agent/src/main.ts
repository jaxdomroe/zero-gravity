import { createInterface } from "node:readline";
import { Conductor } from "./conductor.ts";
import type { Incoming, Outgoing } from "./protocol.ts";

const send = (message: Outgoing): void => {
  process.stdout.write(`${JSON.stringify(message)}\n`);
};

const conductor = new Conductor(send);
const input = createInterface({ input: process.stdin });

input.on("line", (line) => {
  if (!line.trim()) return;
  try {
    conductor.receive(JSON.parse(line) as Incoming);
  } catch (error) {
    console.error("Unreadable message from the app:", error);
  }
});
// The app has quit, or crashed: never keep running without it.
input.on("close", () => {
  conductor.close();
  process.exit(0);
});

void conductor.start();
