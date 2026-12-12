# Plan

Phases in build order, each small enough for one session. Read only the current phase. Status and next step: `docs/progress.md`. Full details of finished phases: `docs/history.md`.

Model, effort and plan mode are only noted for phases that aren't started yet. The finished phases were built before this format and their models weren't recorded.

## Phases 0–10 — all done ✅

0. ✅ **Environment check** (read-only): `swift --version`, `xcode-select -p`, `which brew`. SwiftPM package + git repo + `.gitignore`. Skeleton `tidy --help` / `--version`. (Swift 6.4, Command Line Tools only, no Xcode; brew at `/opt/homebrew`.)
1. ✅ **Safety core:** Trash wrapper, denylist, dry-run plumbing, y/N prompt, sudo-batch prompt (implemented, never executed by the agent), log. Tests on `/tmp/tidy-test/` fixtures.
2. ✅ **`taydic disk`:** volume picker, fast scanner, ncdu-style TUI browser.
3. ✅ **`taydic uninstall`** for `.app` bundles.
4. ✅ **Homebrew** support in `uninstall`.
5. ✅ **`taydic junk`:** caches → large → dev → orphans (orphans last; most risk of false positives).
6. ✅ **Main menu** (`taydic` without arguments).
7. ✅ **Release build + install** to `~/.local/bin` — ask first. Check that `~/.local/bin` is in his `PATH`; if not, tell him the line to add himself.
8. ✅ **Full code review, at max effort**, looking for anything that could remove the wrong thing, before Damba's first real uninstalls. Two reviews (2026-10-18 and 2026-10-19), 12 + 10 findings, all fixed except the ones Damba chose to leave; renamed to `taydic`; installed 0.2.0. Per-finding details: `docs/history.md`.
9. ✅ **`taydic leftovers <name>`** + menu option 4 (2026-10-20, Damba's idea). Installed as 0.3.0.
10. ✅ **What the Roblox test found** (2026-10-21): `~/Library` itself and the temp/cache folders as strict locations, the bundle ID prefix match, the privacy reset with `tccutil`; then orphans in the cache folder. Installed as 1.0.0 and 1.1.0.

## Phase 11 — Test lab: what apps really create (not started)

Planned 2026-12-12, Damba's idea. Every improvement so far came after a real run (Roblox, Helium, Zen). Here we measure first: a read-only script lists what an app creates when it's installed, opened and used, and we compare that with what `taydic uninstall <name> --dry-run` finds. Gaps become fixes (his choice per gap); real paths become regression tests.

- Model: not chosen yet (pick when the phase starts).
- Effort: xhigh (his default since 2026-12-12). Plan mode: not needed; the design is below.
- Several sessions: steps 1–2 in one, then about one app per session.

### The script is READ-ONLY (Damba, 2026-12-12)

`scripts/snap.sh` only reads. Hard rules, checked by a test that greps the script and by reading it line by line before Damba runs it:
- Commands: only `find`, `sort`, `comm`, `awk`, `grep`, `sed` (never `-i`), `wc`, `du`, `getconf`, `date`, `dirname`, `mkdir`, `printf`, and the queries `launchctl list`, `pkgutil --pkgs`, `systemextensionsctl list`, `brew list --cask` / `--formula`.
- Never: `sudo`, `rm`, `mv`, `cp`, `ln`, `touch` outside its own folder, `chmod`, `chown`, `xattr`, `defaults`, `tccutil`, `launchctl` other than `list`, `brew` other than `list`, `pkgutil` other than `--pkgs`, anything over the network.
- It writes only its own new files in `/tmp/tidy-lab/<label>/<step>/` (redirects only into that folder). A step folder that already exists → it stops and says so (pick a new label). Nothing is ever overwritten, deleted or moved, its own output included. `report` writes nothing: it only prints.
- The label: only `a-z`, `0-9` and `-`, so it can't point anywhere else.
- `find` doesn't follow symlinks and stays on one volume (`-xdev`). It skips `~/.Trash`, iCloud Drive (`~/Library/Mobile Documents`) and `~/Library/CloudStorage`, so a listing never makes a cloud folder fetch anything.
- Permission errors go to `errors.txt` and don't stop it.
- The agent never runs it on his real folders (`docs/rules.md`: no scanning his home from the agent), only on fixtures in `/tmp/tidy-test/` (roots and output set by environment variables only the test uses; output then only under `/tmp/tidy-test/`). Damba runs it in his own Terminal (Full Disk Access) and pastes the report.
- `/tmp/tidy-lab` is emptied at a restart: if an installer wants a restart, finish `after` first.

### Steps

1. **Snapshot:** `scripts/snap.sh before|after|gone <label>`. Each lists every path under the roots into `files.txt` (sorted with `LC_ALL=C`), plus the `launchctl list` labels, `pkgutil --pkgs`, `systemextensionsctl list`, `brew list --cask` and `--formula`. `before` also writes `marker` (the start time); `after` also lists existing files changed since then (`find -newer marker`) into `changed.txt`. Roots: `~` (dotfiles too), `/Users/Shared`, `/Applications`, `/Library`, `/usr/local`, `/opt/homebrew`, `/private/etc`, his `/private/var/folders/<xx>/<yyy>` (`T`, `C`, `X`, `0`), `/private/var/db/receipts`. Tested on fixtures. Then Damba runs a **baseline** in his Terminal: `before`, five minutes without installing anything, `after`. That shows how long it takes and what the noise is. If it's too slow, skip big folders that only add noise (his choice).
2. **Report:** `scripts/snap.sh report <label>` prints the new paths (`comm -13`), folded: a new folder shows once with its file count and size (`du`), not every file in it. Two blocks, "probably the app" and "probably noise" (`com.apple.*`, Spotlight, `~/Library/Biome`, …, tuned on the baseline; noise is shown, never hidden). Then the changed files, and the new launchd labels, pkgs, system extensions and brew packages. When `gone` exists, also "still there after the uninstall" (in `gone`, not in `before`). Tested on fixtures.
3. **One app per installation type.** Damba picks the apps and downloads them himself (one he wants anyway is fine). Suggested types: Electron app (ShipIt updater), Chromium browser, sandboxed App Store app, `.pkg` installer with a helper or LaunchDaemon, Homebrew cask (its zap list vs what's really there), app with a login item, game or launcher. Per app: `before` → install, open, use, quit → `after` → `report` → `taydic uninstall <name> --dry-run` → list what taydic misses, and what it offers that isn't the app's.
4. **Fixes:** per gap Damba decides: fix or leave. Fixes go the usual way (code → tests → danger check → his dry-runs → commit); real paths from the reports become regression tests. Weak spots to check (expectations, not proof): the fixed folder list, one level deep (`/Users/Shared`, `~/Documents`, CLI links in `/usr/local/bin`, plug-in folders, deeper nests like Zen's `Caches/Mozilla/updates/…`); dotfiles aren't searched for a plain `.app`; folders named after the maker (`Mozilla`, `Google`); files a `.pkg` postinstall script creates (not in `pkgutil --files`); state that isn't a file (login items, keychain, system extensions).
5. **Real uninstall** with taydic when he wants, then `gone` + `report`: what's left is the score.

Not in the first version: keychain items (`security dump-keychain`) and login items (`sfltool dumpbtm`). First find out with Damba whether they open a dialog or need root; never sudo from the agent. Live per-process tracing (`fs_usage`, `eslogger`) needs root: only if the noise is too much, and only run by Damba himself.

## Phase 12 — Cleanup (not started)

Only when Damba says the project is finished or abandoned.

- Model: not chosen yet (no `/model` list was given for this project; pick when the phase starts).
- Effort: low. Plan mode: not needed.
- Remove dev-only tools listed in docs/tools.md. Ask per tool if it's still needed to run the project. First give the user the full list of commands and explain what each command and flag does. Run nothing until he approves.

## Not planned (left open on purpose)

Nothing else is planned. Left open: #8 of the final review (`taydic uninstall Foo.app` by name says "Nothing matches"; he never types it), spotting protected app containers before the move (with Full Disk Access it doesn't happen to him), grouping the review list per folder too (the full paths help choosing), a license.

Out of scope (his call): the Dock item (Roblox put itself in his Dock; taydic leaves `com.apple.dock` alone), login items (`sfltool` showed nothing left).
