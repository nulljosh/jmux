# jmux loop handoff (2026-12-17)

## Where things stand

- **100.0.0 is the public version.** Every major from 36 to 100 is released on GitHub, signed with Developer ID, notarized and stapled, with x86_64 and arm64 in one app. The site and the book (jmux.jaybulb.com/book, 13 chapters and a PDF) say 100.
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
- **The first real `jmux ship`**: a small issue on a real app, with his three yeses (plan, diff, release). So far it has only run against a stand-in GitHub and agent.
- **Reddit:** a follow-up to dawedev about `jmux worktree clean` (credited in the guide), posted from his account when he's at Safari.
- Product Hunt was scheduled for 2026-12-14 (link in `launch/producthunt.md`); not checked since.

## Restart prompt

```
/loop toward v110 of jmux (the 100s on the roadmap: ship); start from docs/dev/loop-handoff.md; slow QA here before every push; stop at 90% usage then /save
```
