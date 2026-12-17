<p align="center"><img src="docs/icon.png" width="128" alt=""></p>
<h1 align="center">Zero Gravity</h1>
<p align="center">Say what you want done on your Mac, and watch it happen while you keep working.</p>

Hold a key and talk. Zero Gravity starts on the first part of your sentence while you are still saying the rest:

> “Open Google Chrome, go to wikipedia.org, scroll down, and copy the footer.”

It works like a second person at your Mac. It has its own orange cursor, which you can see moving, and it types letter by letter. Your mouse and keyboard stay yours. With two displays, it works on the one you are not using. With one, it works next to you. It knows which display is which, so you can say “my left monitor”, “the MacBook screen” or “my second biggest screen”.

## What you need

- A Mac with Apple silicon (M1 or newer) and macOS 14 or newer
- A [Claude](https://claude.ai) plan that includes Claude Code, such as Pro or Max
- About 4 GB of free space
- It understands English only, for now

## Set it up

1. **Get the files.** Download this project as a ZIP and open it, or use `git clone`.
2. **Run the setup.** Open the **Terminal** app, type `bash` and a space, drag the file `setup.sh` into the window and press Return. It takes a minute or so on a fast connection. If macOS asks to install the “command line developer tools”, click **Install**. The setup continues by itself afterwards.
3. **Follow the window that opens.** It walks you through three permissions and signing in to Claude.

That's all. Run the same step again at any time to update or repair it.

## Use it

| To… | Do this |
| --- | --- |
| Talk | Hold the **right Option key (⌥)** and speak |
| Talk with your hands free | Tap the right Option key **twice**. Tap it once more to finish |
| Talk without touching anything | Say **“Hey Zero Gravity”** and go on speaking, or just speak if it is always listening. [Switch this on first](#listening) |
| Stop everything | Say **“stop”** or press **Esc** |
| Answer a question | Say **“yes”** or **“no”**, or click |
| Change settings and permissions, or quit | Open Zero Gravity again from your Applications folder |
| Switch between manual and automatic mode | Hold the **right ⌘ key** and tap the **right ⌥ key**. [What the modes do](#use-it) |
| Choose the Claude model and how hard it thinks | **Model** and **Effort** in the same window, or in the menu bar icon's menu. **Default** shows what it uses if you don't choose |

Some things to try:

- “Open Notes and write a packing list for a weekend in the mountains.”
- “Find the cheapest one on this page and open it.”
- “Reply to Sam that I'll be ten minutes late.”
- “Set the volume to thirty percent.”
- “Move Safari and Notes to my bigger display, side by side.”
- “Open Music on my MacBook screen.”

It asks before it presses anything that spends money or deletes something for good. In **manual** mode, which is how it starts, it also asks before it sends, deletes or installs something that you did not ask for yourself, and before it runs a command that changes something. In **automatic** mode it skips those questions, though it still asks before commands that can delete or send things away for good. Hold the **right Command key (⌘)** and tap the **right Option key (⌥)** to switch between the two. It recognises these by what the button says, so an oddly named one can slip through, and it can make other mistakes too. Keep an eye on it when something matters.

### Listening

Choose how you start talking under **Listening** in Zero Gravity's window (open it again from your Applications folder), or in its menu bar icon's menu:

- **Push to talk**, the way it starts: only while you hold the right Option key, or after you tap it twice.
- **“Hey Zero Gravity”**: also when you say that first. Say “Hey Zero Gravity, open Notes”, with or without a pause in between.
- **Always on**: everything it hears is an instruction, with no key and no phrase. It also hears what you say to other people, and the television, and Claude decides whether that was meant for it. That uses more of your Claude plan.

The last two keep the microphone on. The right Option key works in all three. Once it has started listening, it keeps listening while it works, so you can add to what you said. It goes back to waiting once it is done and nobody has spoken for several seconds, or when you say “stop”.

## Your privacy

Your voice is turned into text on your Mac, and the recording is never sent or saved. If it waits for “Hey Zero Gravity”, what it hears before that is thrown away on your Mac at once. If it is always listening, everything it hears is sent to Claude as text. What you said, and what the app it is working in shows, is sent to Claude, because that is how Claude knows what to do. Zero Gravity does not save conversations. [Read exactly what goes where.](docs/privacy.md)

## If something is wrong

Run `scripts/doctor.sh` the same way as the setup. It checks everything and tells you what to do. There is more help in [Troubleshooting](docs/troubleshooting.md).

To remove it, run `scripts/uninstall.sh`.

## For developers

The app is C++ and Objective-C++, the agent is TypeScript on the [Claude Agent SDK](https://code.claude.com/docs/en/agent-sdk/overview).

```
native/    the app: speech recognition, control of the Mac, cursor and windows
agent/     turns speech into actions with Claude
scripts/   build, setup, diagnosis and removal
docs/      how it works, privacy, troubleshooting
```

Start with [How it works](docs/architecture.md) and [Contributing](CONTRIBUTING.md).

**If you want to share or sell something based on this:** it signs in with each person's own Claude plan, through the unmodified Claude Code program. [Anthropic's terms](https://code.claude.com/docs/en/legal-and-compliance) allow plans for a person's own use, and do not let developers offer Claude.ai sign-in or plan usage in products for others without approval. Use [API billing](docs/architecture.md#settings) for that.

## License

[MIT](LICENSE). The speech model, the Claude Agent SDK and other parts have [their own terms](NOTICE). Zero Gravity is an independent project and is not made or endorsed by Anthropic.
