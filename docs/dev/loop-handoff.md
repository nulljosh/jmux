# jmux loop handoff (2026-12-13, 1:20 a.m.)

## What the loop is

One real, tested feature per major version until 50.0.0, plus a live Product Hunt launch. At the end, the landing page covers every feature, and both it and the Product Hunt page get opened in Safari. Stop at 90% of the plan usage and run /save. How each earlier release was built is in `loop-notes.md`.

## Where things stand

- **35.1.0 is the public version.** Its zip and DMG are signed with Developer ID and notarized.
- **36 to 40 are committed on local main, not released.** origin/main stops at 9fc495b. Each one is on its own GitHub branch, where CI tests it:

| Version | Commit | What |
|---|---|---|
| 36 | 36379d6 | review a branch, `jmux <folder>`, `top`, `close` |
| 37 | ccbdd9d | undo an agent's turn |
| 38 | b560546 | hibernate idle agents |
| 39 | ab20a82 | Gemini CLI hooks, agents without hooks |
| 40 | 807d562 | files pane |

- All five compile. None has passed a full QA run. An early v36 run on a busy Mac failed some fleet, side panel and runner checks. Three failures were test mistakes, since fixed. The others are unexplained, so compare them with CI.
- CI was slow tonight: at 1:17 a.m. v36 and v38 were running and v37, v39 and v40 were queued.
- The `wip` branch on GitHub is a backup of local main.
- **Product Hunt is scheduled, not live:** Monday 2026-12-14, 12:01 a.m. Pacific (1:01 a.m. on the Mac). Link in `launch/producthunt.md`. Product categories are still empty.
- **Reddit:** r/SideProject and r/coolgithubprojects are posted, links in `launch/reddit/`. r/macapps waits for karma.
- **Hacker News:** Joshua comments there personally first. No generated comments, no bot.

## Next, in order

1. Read CI for v36 to v40 (`gh run list -R nulljosh/jmux -w CI`). Fix what fails.
2. Release in order: push main up to that commit, then `scripts/release.sh` from a clean checkout of it. It builds, notarizes and publishes. Update the check count on the landing page by hand, then `npx wrangler deploy -c site/wrangler.toml`.
3. After 1:01 a.m. Monday, check the Product Hunt page is live, open it in Safari, fill in categories, add the README badge (`python3 ~/.claude/skills/launch/badge.py jmux`).
4. Planned: 41 more browser verbs, 42 saved layouts, 43 a to-do list per workspace, 44 import from cmux, 45 flows in other languages, 46 flow video, 47 cost per session, 48 search across panes and wait for text, 49 scheduled prompts, 50 welcome and doctor, plus a landing page refresh that covers everything.

`scripts/bump.py <version> <roadmap line> <landing pill> <guide bullet>` does the version bump.

## Restart prompt

```
/loop until version 50 of jmux AND it is live on Product Hunt; start from docs/dev/loop-handoff.md; stop at 90% usage then /save; when done open the landing page (covering all the features) and the Product Hunt link in Safari
```
