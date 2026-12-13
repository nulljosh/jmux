# jmux

Swift/AppKit terminal for coding agents, macOS 13+. `./build.sh` builds, `./qa.sh` runs the headless checks (CI runs them too).

- `Sources/jmux`: the app. `bin/jmux`: the CLI. `ios/`: the iPhone app (xcodegen, `ios/qa.sh`). `site/`: jmux.jaybulb.com (`npx wrangler deploy`).
- `docs/`: the guide, roadmap, brand notes and loop handoff (`docs/LOOP-HANDOFF.md` holds the release loop's state).
- Every release updates the landing page (hero pill, check count, a chapter) and the guide.
