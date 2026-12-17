# Privacy

| What | Where it goes |
| --- | --- |
| Your voice | Stays in this Mac's memory. The microphone is only open while you hold the key or talk hands-free, unless you choose “Hey Zero Gravity” or Always on |
| The words you said | Sent to Claude |
| What is said before “Hey Zero Gravity” | Stays in this Mac's memory, and is never sent, shown or saved. See below |
| Text and buttons in the app it works in | Sent to Claude along with what you say, and after each step. At first that is the app you are in, until it switches to another |
| Pictures of a window or display | Sent to Claude, only when text is not enough |
| The clipboard | Sent to Claude when a task involves copying or reading it |
| Passwords | Contents of password fields are not read. Claude is told never to type passwords or card numbers |
| Conversations | Not saved by Zero Gravity or by Claude Code on this Mac. They are gone when you quit, and it starts over if you come back after more than ten minutes |
| Your Claude sign-in | Handled by Anthropic's own Claude Code program. Zero Gravity never sees or stores it |

Zero Gravity has no servers, no analytics and no account of its own. Besides Claude, it only connects to the websites you ask for. The setup downloads from nodejs.org, npmjs.org and huggingface.co.

Anthropic handles what it receives according to your plan and your settings there. That includes how long it is kept and whether it may be used for training. See [Claude Code data usage](https://code.claude.com/docs/en/data-usage) and your [privacy settings](https://claude.ai/settings/data-privacy-controls).

## If you switch on “Hey Zero Gravity”

The microphone then stays on, and macOS shows its orange dot all the time. Speech is turned into text on this Mac to look for the phrase. Only the last few words are kept for that, and they are gone after about a second of quiet.

From the phrase on, **everything** the microphone hears is sent to Claude as text, including other people in the room and the television. The panel at the bottom of the screen shows what it hears. This ends once the work is done and nobody has spoken for several seconds, when you say “stop”, or when you press Esc.

It does not listen while the screen is locked. Anyone near an unlocked Mac can say the phrase, just as they could use its keyboard.

## If you choose Always on

The microphone stays on, and there is no phrase to wait for: **everything** it hears is sent to Claude as text, including other people in the room, calls and the television. Claude is told that it may be overhearing, and to do nothing when what it hears is not meant for it, but it can still act on something that was not meant for it. Silence and noise without words are not sent. As with the phrase, it does not listen while the screen is locked.

## Something confidential

**Before you use it with something confidential:** close or leave that app first, since Claude is shown what the app it works in shows.

On this Mac it keeps the speech model and optional settings in `~/Library/Application Support/Zero Gravity`, and technical error messages from the current run in `~/Library/Logs/Zero Gravity.log`.
