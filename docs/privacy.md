# Privacy

| What | Where it goes |
| --- | --- |
| Your voice | Stays in this Mac's memory. The microphone is only open while you hold the key or talk hands-free |
| The words you said | Sent to Claude |
| Text and buttons in the app it works in | Sent to Claude along with what you say, and after each step. At first that is the app you are in, until it switches to another |
| Pictures of a window or display | Sent to Claude, only when text is not enough |
| The clipboard | Sent to Claude when a task involves copying or reading it |
| Passwords | Contents of password fields are not read. Claude is told never to type passwords or card numbers |
| Conversations | Not saved by Zero Gravity or by Claude Code on this Mac. They are gone when you quit, and it starts over if you come back after more than ten minutes |
| Your Claude sign-in | Handled by Anthropic's own Claude Code program. Zero Gravity never sees or stores it |

Zero Gravity has no servers, no analytics and no account of its own. Besides Claude, it only connects to the websites you ask for. The setup downloads from nodejs.org, npmjs.org and huggingface.co.

Anthropic handles what it receives according to your plan and your settings there. That includes how long it is kept and whether it may be used for training. See [Claude Code data usage](https://code.claude.com/docs/en/data-usage) and your [privacy settings](https://claude.ai/settings/data-privacy-controls).

**Before you use it with something confidential:** close or leave that app first, since Claude is shown what the app it works in shows.

On this Mac it keeps the speech model and optional settings in `~/Library/Application Support/Zero Gravity`, and technical error messages from the current run in `~/Library/Logs/Zero Gravity.log`.
