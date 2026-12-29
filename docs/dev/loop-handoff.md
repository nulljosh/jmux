# jmux loop handoff (2026-12-17, evening)

## Where things stand

- **10.1.0 is the public version** (2026-12-29). The 100.x numbers were inflated; see CLAUDE.md, Versioning. The old restart prompt aims at a version number: aim at roadmap rows instead.

- **100.1.0 is the public version** (2026-12-26): Codex's limits in the plan meter. What's New (branch `whats-new`, paused) was planned as 100.1.0, so it now ships as 100.2.0.
- Every major from 36 to 100 is released on GitHub, signed with Developer ID, notarized and stapled, with x86_64 and arm64 in one app. The site and the book (jmux.jaybulb.com/book, 13 chapters and a PDF) say 100.
- What each version added is in `versions.md`. What comes next is in `../roadmap.md`, under "v100 to v1000".
- Main and every release passed all 1,000 checks on GitHub (nine QA files, one Mac each).

## How a release goes

1. Build it on a branch named for the version (`v101`). CI tests that branch; when the same commit lands on main, the `seen` job skips the Macs.
2. Run the QA files here first, slowly, the way GitHub's Macs run them: `JMUX_SLOW=2 SHELL=/bin/bash ./qa.sh "" qa/<file>.sh`. Push nothing that hasn't passed here. Joshua gets an email for every red run.
3. `scripts/bump.py <version> <roadmap line> <landing pill> <guide bullet>`, then the landing page's check count. A new major version needs a place in a book chapter's `covers:` line, or `python3 scripts/book.py --check` fails.
4. Merge to main, then `scripts/release.sh` from a clean checkout. It builds, notarizes and publishes. Deploy the site with `npx wrangler deploy -c site/wrangler.toml`.
5. Download the release and check it: the version, both chips, `spctl` says Notarized Developer ID, `stapler validate` passes.

## CI lessons

- The Macs are `macos-15-intel`, at most two at a time. "The job was not acquired by Runner" means GitHub had no Mac for 15 minutes: `gh run rerun <id> --failed`, not a bug.
- The runners have an 80-letter host name. A check that reads the screen can see a wrapped prompt, so checks read files where they can, and CI sets a short `PS1`.
- `JMUX_SLOW=2` doubles every `sleep` in the checks. A wait that must not stretch uses `command sleep`. A stand-in agent that must still be running uses `sleep 600`.

## Waiting on Joshua

- **The Apple push key** for iPhone alerts: the .p8 file and its key ID become the Worker secrets `APNS_KEY` and `APNS_KEY_ID` (see `site/wrangler.toml`). He saves the file on the Mac; it never goes in chat or the repo.
- **The first real `jmux ship`**: ergot#47 (34 titles end in an ellipsis), with his three yeses (plan, diff, release). So far ship has only run against a stand-in GitHub and agent.
  It needs v100 running: on 2026-12-17 the iMac's jmux was still 35.1 and in use, and an update relaunches it, so Joshua updates it himself (Settings, Check for Updates). Then, from the ergot folder: `jmux ship 47 --agent "claude --permission-mode acceptEdits"`, so the plan can be written without a prompt nobody answers.
- **Reddit:** a follow-up to dawedev about `jmux worktree clean` (credited in the guide), posted from his account when he's at Safari.
- Product Hunt was scheduled for 2026-12-14 (link in `launch/producthunt.md`); not checked since.

## Restart prompt

```
/loop on jmux roadmap rows 101 to 110 (ship), semver per CLAUDE.md; start from docs/dev/loop-handoff.md; slow QA here before every push; stop at 90% usage then /save
```
