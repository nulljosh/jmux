# jmux

Swift/AppKit terminal for coding agents, macOS 13+. `./build.sh` builds, `./qa.sh` runs the headless checks in `qa/` (CI runs each file on its own Mac; `./qa.sh "" qa/3-fleet.sh` runs one).

- `Sources/jmux`: the app. `bin/jmux`: the CLI. `ios/`: the iPhone app (xcodegen, `ios/qa.sh`). `site/`: jmux.jaybulb.com (`npx wrangler deploy -c site/wrangler.toml`). `examples/`: plugins to copy.
- `docs/`: the guide, roadmap and brand notes. `docs/dev/loop-handoff.md` holds the release loop's state.
- Every release updates the landing page (hero pill, check count, footer status line; a new section only for headline features, the page stays short) and the guide.

## The loop

State and restart prompt: `docs/dev/loop-handoff.md`. How each release was built: `docs/dev/loop-notes.md`.
