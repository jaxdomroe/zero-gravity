# Troubleshooting

First run `scripts/doctor.sh`: open Terminal, type `bash` and a space, drag the file in and press Return.

**I can't find the icon in the menu bar.** If the menu bar is full, macOS hides icons behind the notch. Everything still works. Open Zero Gravity again from your Applications folder to see its window.

**“Setup.command” cannot be opened.** macOS may block double-clicking scripts that came from the internet. Use Terminal, as described in the [README](../README.md#set-it-up).

**Nothing happens when I hold the key.** It is the *right* Option key. Open Zero Gravity again and check that every permission has a green tick. Right after an installation, speech recognition needs a few seconds to get ready.

**It does not react to “Hey Zero Gravity”.** Choose it under Listening in Zero Gravity's window first. It needs every permission there except Screen Recording, and a Claude sign-in. Say all three words. Loud music or a noisy room can drown them out, and the talk key always works.

**Music sounds worse in my wireless headphones.** Most Bluetooth headphones switch to a lower quality while their microphone is on, and “Hey Zero Gravity” keeps it on. Choose your Mac's own microphone in System Settings › Sound › Input.

**A permission is switched on, but has no green tick.** macOS ties permissions to one exact version of the app. In System Settings › Privacy & Security, open that permission, remove Zero Gravity with “−” and allow it again. For Screen Recording, also quit and reopen Zero Gravity.

**It asks for permissions again after an update.** That is normal. The app is built on your own Mac and has no paid Apple certificate, so macOS treats every version as a new app.

**It hears the wrong words.** Check the microphone in System Settings › Sound › Input. Names are hardest. Say “no, I meant …” and it will correct itself.

**It says that my plan's limit is reached.** Zero Gravity uses the same allowance as Claude and Claude Code. Wait until it resets.

**It moved my mouse.** A few apps only react to the real pointer, so it borrows yours for a moment, as a last resort.

**One app does not work well.** Some apps tell macOS little about their contents, such as games and some drawing programs. It then works from pictures, which is slower and less exact.
