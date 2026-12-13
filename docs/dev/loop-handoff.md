# jmux loop handoff (2026-12-13, afternoon)

## What the loop is

One real, tested feature per major version until 50.0.0, plus a live Product Hunt launch. At the end, the landing page covers every feature, and both it and the Product Hunt page get opened in Safari. Stop at 90% of the plan usage and run /save. How each earlier release was built is in `loop-notes.md`.

## Where things stand

- **40.0.0 is the public version.** It carries 36 to 40, is notarized, and passed 682 checks. Landing page deployed.
- **41 to 43 are on local main, not released.** They ship together as 43.0.0. CI is testing e708db0 on the `v43` branch.
  - 41: how long each agent has waited and its last event, `jmux agents`
  - 42: new worktrees start with `node_modules` as APFS clones, `worktree-copy`
  - 43: `jmux issue 12` and `jmux issues`
- The first v43 run failed three checks. One was a real bug, now fixed (a finished shell command replaced the agent's last event). One was a missing `--lines` in the test.
- `wip` on GitHub is a backup of local main.
- **The Dock still has 35.1.0.** Three Claude sessions run inside that jmux (Joshua Tree, Kernel, notes), and a restart kills them. Swap only when Joshua says so.
- **Product Hunt is scheduled, not live:** Monday 2026-12-14, 12:01 a.m. Pacific (1:01 a.m. on the Mac). Link in `launch/producthunt.md`. Categories are still empty.
- **Reddit:** r/SideProject and r/coolgithubprojects are posted. Two r/SideProject comments wait for Joshua's reply: are worktrees cleaned up, and hooks or notifications. He answers them himself.
- **Hacker News:** Joshua comments there first. No generated comments, no bot that posts.

## Next, in order

1. `gh run list -R nulljosh/jmux -w CI -b v43`. If it passed: set the check count on the landing page, commit, push main, run `scripts/release.sh`, write real release notes, then `npx wrangler deploy -c site/wrangler.toml`.
2. After 1:01 a.m. Monday: check the Product Hunt page is live, open it in Safari, fill in categories, add the README badge (`python3 ~/.claude/skills/launch/badge.py jmux`).
3. Joshua's notes: check the landing page at every size, and turn its screenshot into a native HTML demo visitors can use.
4. Versions left, 44 to 50. Ideas: park work that is in review and bring it back when the pull request changes, saved layouts, search and wait for text across panes, cost per session, a `--demo` mode, import from cmux, then welcome and doctor with a landing page that covers everything. jmux.build (a different jmux, on tmux) already has tickets, parking and a demo.

`scripts/bump.py <version> <roadmap line> <landing pill> <guide bullet>` does the version bump. Test a version by pushing it to a `v*` branch.

## Restart prompt

```
/loop until version 50 of jmux AND it is live on Product Hunt; start from docs/dev/loop-handoff.md; stop at 90% usage then /save; when done open the landing page (covering all the features) and the Product Hunt link in Safari
```
