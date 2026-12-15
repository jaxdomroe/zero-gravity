# Contributing

## Getting started

Run `./setup.sh` once. After that:

```sh
make -C native            # the app
make -C native test       # its unit tests
cd agent && npm run build # the agent, type-checked
npm test                  # its tests
scripts/bundle.sh         # build/Zero Gravity.app
```

`npm` needs Node 22 or newer. Setup keeps its own copy in `.tools/`.

`make -C native integration` drives a real Chrome window while a stand-in for the user types in another one. Your terminal needs the Accessibility and Screen Recording permissions for it. Do not touch the Mac while it runs.

`make -C native wake` checks the wake phrase against the real speech model, with the Mac's own voices. It uses neither the microphone nor Claude. Run it after a change to `listener` or `wake_phrase`.

To try a spoken sentence without speaking, make a recording and play it to the app:

```sh
say -o hello.aiff "Open Notes and write a haiku"
ZERO_GRAVITY_TRACE=1 \
ZERO_GRAVITY_NODE="$(which node)" \
ZERO_GRAVITY_AGENT="$PWD/build/agent/agent.mjs" \
ZERO_GRAVITY_CLAUDE="$PWD/agent/node_modules/@anthropic-ai/claude-agent-sdk-darwin-arm64/claude" \
build/native/ZeroGravity --play hello.aiff
```

This uses your Claude plan and really does what the recording says.

## Branches

- `development` is where work comes together. Branch from it as `feature/…` or `fix/…`, test, and merge back.
- `master` is for releases only.

## Style

- `.clang-format` and `.editorconfig` settle the formatting. Scripts have to pass `shellcheck`.
- What can be decided without macOS goes in `native/src/core`, with a unit test.
- A change to `agent/src/policy.ts` needs a test for what it now allows and for what it still stops.
- Comments explain why, in plain words.
