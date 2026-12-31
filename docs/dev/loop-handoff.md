# jmux loop handoff (2026-12-29, evening)

## Where things stand

- **10.1.0 is the public version** (2026-12-29): GitHub release, Developer ID signed, notarized and stapled, x86_64 and arm64 in one app. The landing page (jmux.jaybulb.com) is rebuilt around the new icon and deployed. The old 100.x numbers were inflated; 100.x installs need one manual download to get 10.1.0.
- Security fixes are in: ssh hosts can only report status, preview links can't run script, only jmux's own review pages send comments, and an update must carry the same Developer ID.
- `jmux hooks setup` works on an ssh host. README refreshed.
- Packs made for 11.0 to 100.1 still install.
- **Open test failures** (also in `../roadmap.md`, top section): the last full run was 999 passed, 3 failed. Two are open: the side panel width test, and the help check at the end of the tasks file. The third (old catalog packs asking for jmux 90) was fixed in the app afterwards.
- Fixes made after that run were not fully retested, and the last QA file did not finish. Nothing after the run is proven yet.
- **10.2.0** (2026-12-30): colour shows on the selected workspace, Colour and Group menus tick the current choice, ⇧⌘R renames in a prompt at the top when the sidebar is hidden, plus the Settings tabs below. **Released** 2026-12-30, notarized, both chips; it is the public version. Local QA: terminal (310) and agents (213) files pass; fleet has one failure, the known side panel width one (#21, PR 23 has a one-line fix, untested on this Mac). Files 4 to 9 were not finished here. It shipped before GitHub CI run 52757904774 finished: check that run, and patch if it is red. Never run QA files side by side on the Mac Mini, or next to a build: it overloaded the machine.
- **10.3.0** (2026-12-31): sidebar widths, memory, plugin and port scan fixes, side panel width (#21). Terminal and fleet QA ran here (one timing flake, rechecked); the other files are left to CI: check its run on main, patch if red.
- **On main, not in 10.1.0 yet** (2026-12-29, evening): Settings split into five tabs (Appearance, Terminal, Agents, Devices, General). The site's hero is an interactive working demo with the headline and download inside it, a phone-first pass, a plan meter that moves, and a footer you can play with. Site is deployed; the 10.1.0 release is not rebuilt.

## Next, in order

1. Rerun the full QA here, slowly: `JMUX_SLOW=2 SHELL=/bin/bash ./qa.sh "" qa/<file>.sh` for each file. Start with the side panel width and tasks help checks, then the file that did not finish.
2. Fix the two open failures, then push nothing that hasn't passed here.
3. Once green, check the GitHub run on main and the release download (version, both chips, `spctl` Notarized, `stapler validate`).
4. Then the next roadmap rows, starting at 101 (ship), semver per CLAUDE.md.

## Waiting on Joshua

- **The Apple push key** for iPhone alerts: the .p8 file and its key ID become the Worker secrets `APNS_KEY` and `APNS_KEY_ID` (see `site/wrangler.toml`). He saves the file on the Mac; it never goes in chat or the repo.
- **The first real `jmux ship`**: ergot#47, with his three yeses (plan, diff, release). So far ship has only run against a stand-in GitHub and agent.
- **Reddit:** a follow-up to dawedev about `jmux worktree clean`, posted from his account when he's at Safari.

## Restart prompt

```
/loop on jmux: rerun the full QA slowly (JMUX_SLOW=2 SHELL=/bin/bash ./qa.sh "" qa/<file>.sh) and fix the two open failures in docs/roadmap.md ("Open test failures"); start from docs/dev/loop-handoff.md; push nothing that hasn't passed here; stop at 90% usage then /save
```
