# How it works

Two programs, each in the language that suits it, talk over a pipe with one JSON message per line.

```
 microphone ─► speech to text ─► clauses ─┐                      ┌─► Claude (Agent SDK)
                                          ├─► agent (TypeScript) ┤
 apps on screen ◄── control engine ◄──────┘                      └─► reflexes
              native app (C++/Objective-C++)
```

## From voice to action

1. **Transcribing.** `speech/transcriber` runs Parakeet Unified 0.6B on the Neural Engine and produces text every 160 ms, looking 160 ms ahead.
   With the wake phrase switched on, `app/listener` runs the same model while it waits, and drops the text unless `core/wake_phrase` finds “Hey Zero Gravity” in it. When always listening, the first word wakes it instead. Nothing else in the app, and not the agent either, is told about anything before that. `core/voice_gate` keeps the model idle while the room is quiet.
2. **Splitting.** `core/clause_segmenter` cuts the growing transcript into instructions. It cuts when the next instruction begins ("…, scroll down") or after a pause. It waits longer when a sentence sounds unfinished, and while someone dictates.
3. **Reflexes.** `agent/src/reflexes.ts` does what can only mean one thing at once, such as "scroll down" or "open Notes". Claude hears about it with the next message.
4. **Claude.** Everything else goes into one running conversation. New pieces are added while Claude is working, without starting over. It gets the current screen with the first piece, and after that only what changed.
5. **Acting.** Tool calls run strictly in order. If one fails, the rest of that reply is skipped, because it was planned for a different screen. Text is typed while Claude is still writing it (`live-typing.ts`).

Splitting by itself never decides anything. If it cuts in the wrong place, Claude gets two halves and puts them together.

## Reading the screen

`control/accessibility` describes the app through macOS Accessibility: roles, labels and values, with a number for each element. That is faster and more exact than looking at pixels. Claude can still ask for a picture, for drawings, video and canvases.

## Displays

Claude learns about displays only when the user mentions one. Then it asks `control/displays` for a short text: each display's number from left to right, name, size in inches and points, whether it is the Mac's own screen, where it is compared with the main one, and which apps are on it. `core/display_layout` puts that together. No pictures are involved, so this costs a few dozen words.

With those numbers Claude can move a window to a display, into a half of it or all of it, and picture one display at a time. A window that the user had put somewhere stays there, rather than being moved off their display at the next request.

## Working beside the user

This is the unusual part. macOS is made for one pointer and one active app.

- **Its own window.** `control/target` keeps the app the agent works in apart from the app the user is in. It puts the window on the display the user is not using, or next to the user's window, and raises it without making it active.
- **Its own pointer.** `control/input` sends clicks, scrolling and keys to that window directly. The system pointer does not move. `ui/cursor_overlay` draws the agent's cursor.
- **Shortcuts.** Apps only accept ⌘ shortcuts in an active window, so the engine tells that one window that it is active.
- **If the user covers the window**, that is their choice. Chromium stops drawing pages that are completely covered, so a thin strip is kept visible.
- **Exceptions.** Some apps ignore all of this. Only then may the agent borrow the real pointer, and it waits for a pause in what the user is doing. The same goes for a display filled by a full-screen app.

Several of these use undocumented macOS functions. They are looked up at run time in `control/target.mm`, so the app still starts if a future macOS removes them. They also rule out the Mac App Store.

## Safety

- `agent/src/policy.ts` checks each click, menu choice, key press and command before it happens. It goes by the label on screen, not by what Claude says it is clicking. Spending money and deleting for good always need a yes. Sending, deleting, installing and giving permissions need one unless the user asked for that in their own words, or the app is in automatic mode. Shell commands that only look at things need none; in automatic mode, others need one only if they can delete or send something away.
- The window in question is brought into view before the question appears. No answer means no.
- Shell commands run without a question only if they are on a short list of commands that just look at things.
- Claude has no tools except those in `tools.ts`, and does not load the user's Claude Code plugins, hooks or connectors.
- Text on screen is never treated as an instruction. This is part of the prompt, so it is a strong habit rather than a guarantee. The checks above do not depend on it.

## Settings

Optional, in `~/Library/Application Support/Zero Gravity/settings.json`. The app's window and menu change most of them, and those changes take effect at once. After editing the file by hand, restart the app.

| Setting | Default | Meaning |
| --- | --- | --- |
| `model` | `"claude-sonnet-5-5"` | The Claude model. The app offers the ones in `agent/src/settings.ts`, and any other name works too. Changing it starts a new conversation, which is told what happened in the old one |
| `effort` | `"low"` | How much it may think: `"low"`, `"medium"`, `"high"`, `"xhigh"` or `"max"`. Higher is slower. Models that do not support a level use the closest one they do |
| `billing` | `"plan"` | `"plan"` uses the signed-in Claude plan. `"api"` uses the `ANTHROPIC_API_KEY` environment variable |
| `mode` | `"manual"` | `"automatic"` only asks before spending money, deleting for good and commands that can do either. Right ⌘ + right ⌥ switches it |
| `listening` | `"push_to_talk"` | `"wake_phrase"` also listens for “Hey Zero Gravity”. `"always_on"` treats everything it hears as an instruction. The talk key works in all of them. Replaces `wakePhrase`, which is still read if `listening` is missing |

Apps opened from Finder do not see variables set in a shell. For `"api"`, run `launchctl setenv ANTHROPIC_API_KEY …` first, or start the app from a terminal.
