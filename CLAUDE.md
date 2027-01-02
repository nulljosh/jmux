# jmux

Swift/AppKit terminal for coding agents, macOS 13+. `./build.sh` builds, `./qa.sh` runs the headless checks in `qa/` (CI runs the files four at a time on one Mac, `JMUX_JOBS=4`; on your own Mac leave them in turn. `./qa.sh "" qa/3-fleet.sh` runs one).

- `Sources/jmux`: the app. `bin/jmux`: the CLI. `ios/`: the iPhone app (xcodegen, `ios/qa.sh`). `site/`: jmux.jaybulb.com (`npx wrangler deploy -c site/wrangler.toml`). `examples/`: plugins to copy.
- `docs/`: the guide, roadmap and brand notes. `docs/dev/loop-handoff.md` holds the release loop's state.
- Every release updates the landing page (hero pill, check count, footer status line; a new section only for headline features, the page stays short) and the guide.

## The loop

State and restart prompt: `docs/dev/loop-handoff.md`. How each release was built: `docs/dev/loop-notes.md`.

## Versioning

Fix is a patch, feature is a minor, major only on Joshua's call. Roadmap steps (v101 to v1000) are not versions. 11.0 to 100.1 were inflated; 10.1.0 resumes the line.
