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

- Model: Opus 5.5 (his choice, 2026-12-12).
- Effort: xhigh (his default since 2026-12-12). Plan mode: not needed; the design is below.
- Several sessions: steps 1–2 in one, then about one app per session.
- Decided at the start (2026-12-12): the script in bash (macOS's own 3.2, nothing to install), its test in Swift (`Tests/TidyCoreTests/SnapScriptTests.swift`, part of `swift test`). The test runs the script on fixtures, and with it the read-only queries for real (his exception, see `docs/rules.md`).

### The script is READ-ONLY (Damba, 2026-12-12)

`scripts/snap.sh` only reads. Hard rules, checked by a test (an allowlist of the programs it may run, the exact form of each, where it writes; a second test feeds it lines that break a rule and checks each is caught) and by an independent review (an agent from a clean slate, 2026-12-12; Damba didn't read it himself, his choice):
- Commands: only `find`, `sort`, `comm`, `awk`, `du`, `getconf`, `date`, `dirname`, `mkdir`, `printf`, `umask`, `cd -P`/`pwd -P` (test mode only), and the queries `launchctl list`, `pkgutil --pkgs`, `systemextensionsctl list`. Homebrew itself is never run (Damba, 2026-12-12, after the review: not part of macOS, and a future `brew list` might write caches); its packages show as folders in `/opt/homebrew/Caskroom` and `Cellar` in `files.txt`. No `launchctl print system` either (his call: only if an app in step 3 needs it).
  - `#!/bin/bash -p` (no functions or `BASH_ENV` from the environment) and `PATH=/usr/bin:/bin:/usr/sbin:/sbin`, so only macOS's own tools run, never a look-alike earlier in his PATH. `umask 077`: its files are his only.
- Never: `sudo`, `rm`, `mv`, `cp`, `ln`, `touch` outside its own folder, `chmod`, `chown`, `xattr`, `defaults`, `tccutil`, `launchctl` other than `list`, `brew`, `pkgutil` other than `--pkgs`, anything over the network.
- It writes only its own new files in `/tmp/tidy-lab/<label>/<step>/` (redirects only into that folder). A step folder that already exists → it stops and says so (pick a new label). Without `summary.txt` in it, an earlier run didn't finish: it says that instead, and Damba removes that folder himself and runs the step again. The message gives only the path: `rm` never appears in the script, not even as text (Damba, 2026-12-12). Nothing is ever overwritten, deleted or moved, its own output included. `report` writes nothing: it only prints.
  - Its folders get mode 700 (the lists hold the names of all his files) and must be his own and not a link, or it stops. A plain `>` can't overwrite (`set -C`). It refuses to run as root. If writing a list fails (a full disk), it stops before `summary.txt`, so the step counts as unfinished.
  - Paths it builds on: absolute, no `.`/`..` parts, no `//` or `/` at the end, no wildcard characters or backslash (`find -path` would read those as a pattern). In test mode `SNAP_TEST_DIR` is resolved to its real path (links followed), which must be inside `/private/tmp/tidy-test/`.
  - `sort -T <step folder>`: sort's own temp files for big lists go there, and sort removes them itself. So nothing lands in his temp folder `T`, which is one of the roots.
- The label: only `a-z`, `0-9` and `-`, so it can't point anywhere else.
- `find -P -x` doesn't follow symlinks and stays on one volume (`-x` is macOS's current name for `-xdev`). It skips `~/.Trash`, iCloud Drive (`~/Library/Mobile Documents`), `~/Library/CloudStorage`, and `~/Desktop` and `~/Documents` (iCloud keeps those too; Damba looks after them himself and keeps iCloud private, 2026-12-12), so a listing never makes a cloud folder fetch anything.
- Permission errors go to `errors.txt` and don't stop it.
- The agent never runs it on his real folders (`docs/rules.md`: no scanning his home from the agent), only on fixtures in `/tmp/tidy-test/` (roots and output set by environment variables only the test uses; output then only under `/tmp/tidy-test/`). Damba runs it in his own Terminal (Full Disk Access). The report (`scripts/report.sh`) is the one exception: it only reads the lab and measures new paths with `du`, writes nothing, and Claude may run it for real (Damba, 2026-12-16), so he doesn't paste output. Full Disk Access stays on from `before` through `gone`, or protected folders (`~/Library/Containers`, …) differ between snapshots (in the script's header and usage).
- `/tmp/tidy-lab` is emptied at a restart: if an installer wants a restart, finish `after` first.
- Known limits (review, 2026-12-12): reading a folder sets that folder's access time (macOS does it; files keep theirs), which taydic's `junk` "Large & old" uses for packages (`.app`, `.photoslibrary`, …) of 100 MB to 1 GB; `taydic junk` itself does the same when it measures them. A name with a newline breaks into two lines. `changed.txt` means "modification time newer": a file replaced with its old time is missed. `launchctl list` without root shows only his own jobs (a LaunchDaemon shows only as its plist in `files.txt`). A network mount inside `~` is looked at (not entered), which could hang on a dead server.

### Steps

1. **Snapshot:** `scripts/snap.sh before|after|gone <label>`. Each lists every path under the roots into `files.txt` (sorted with `LC_ALL=C`), plus the `launchctl list` labels, `pkgutil --pkgs` and `systemextensionsctl list`. `before` also writes `marker` at the end of its listing (so what macOS touches during the run doesn't count as changed); `after` also lists existing files changed since then (`find -newer marker`) into `changed.txt`, without folders (`! -type d`, 2026-12-12: a folder's time changes whenever something inside comes or goes, which `files.txt` already shows; links stay, e.g. CLI links an installer makes again). Each step ends with `summary.txt` (counts, time); `after` and `gone` need a finished `before` (with its `summary.txt`). Roots: `~` (dotfiles too), `/Users/Shared`, `/Applications`, `/Library`, `/usr/local`, `/opt/homebrew`, `/private/etc`, his `/private/var/folders/<xx>/<yyy>` (`T`, `C`, `X`, `0`), `/private/var/db/receipts`. Tested on fixtures. Then Damba runs a **baseline** in his Terminal: `before`, five minutes without installing anything, `after`. That shows how long it takes and what the noise is. Commands: `~/tidy/scripts/snap.sh before baseline`, five minutes of normal use without installing anything, `~/tidy/scripts/snap.sh after baseline`; check with `ls -la /tmp/tidy-lab/baseline/before /tmp/tidy-lab/baseline/after` (folders `drwx------`, files `-rw-------`). If it's too slow, skip big folders that only add noise (his choice).
2. **Report:** `scripts/report.sh <label>` (a separate script that can't write anything: no file, folder or temp file, output to the terminal only; Damba, 2026-12-16) prints the new paths (`comm -13`), folded: a new folder shows once with its file count and size (`du`), not every file in it. Two blocks, "probably the app" and "probably noise" (macOS's own folders and the apps running during every test: Claude, Claude Code, macshot, his call; prefixes tuned on the baseline of 2026-12-16; noise is counted per rule, never hidden). Then the changed files, and the new launchd labels, pkgs and system extensions (new Homebrew packages are new folders in `/opt/homebrew/Caskroom` and `Cellar`). When `gone` exists, also "still there after the uninstall" (in `gone`, not in `before`). Tested on fixtures.
3. **One app per installation type.** Damba picks the apps and downloads them himself (one he wants anyway is fine). Suggested types: Electron app (ShipIt updater), Chromium browser, sandboxed App Store app, Homebrew cask (its zap list vs what's really there), app with a login item, game or launcher. No `.pkg` installer (Damba, 2026-12-16: he never installs them, so Zoom is out). Only apps he doesn't have now (old leftovers would muddy the result). **His pick (2026-12-16):** Obsidian (Electron, .dmg he downloads), Vivaldi via `brew install --cask vivaldi`, which he runs himself (Chromium browser and cask in one), CotEditor (App Store, a plain text editor; he swapped it in for Amphetamine, 2026-12-16: he wanted something simple, and Amphetamine felt like it might clash with `caffeinate`, though power assertions don't clash). Not: Discord (installed), Chrome (installed and removed often for the Claude extension), Steam (he doesn't game on this Mac), Rectangle/Stats (Vivaldi covers the cask). Found while checking (read-only): `~/Library/Application Support/{Arc,BraveSoftware/Brave-Browser,Chromium,com.operasoftware.Opera,Microsoft Edge,Vivaldi}` hold only `NativeMessagingHosts/com.anthropic.claude_code_browser_extension.json`, written by Claude Code on 2026-11-11 for every Chromium browser it knows, installed or not. Not browser leftovers. Watch what taydic offers for Vivaldi's folder, with another app's file in it. Per app: `before` → install, open, use, quit → `after` → `report` → `taydic uninstall <name> --dry-run` → list what taydic misses, and what it offers that isn't the app's.
4. **Fixes:** per gap Damba decides: fix or leave. **His decisions (2026-12-16, after CotEditor and Vivaldi; details in `docs/history.md`):**
   - *Recent-documents list* (`~/Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments/<bundle id, lower case>.sfl4`): find out first (read-only) whether moving it is safe while macOS runs; if so, offer it for the Trash.
   - *iCloud registration* (`CloudDocs/session/containers/iCloud.<bundle id>`) and *Biome* (`~/Library/Biome/…/sourceIdentifier=<bundle id>`): leave them (macOS's internal databases).
   - *Dotfiles outside `~/Library`* (Vivaldi's `~/.local/share/.vivaldi_reporting_data`): yes, taydic may look further: `~/.local/share`, `~/.local/state`, `~/.config`, `~/.cache`, names with the app's name as a whole word. Asked separately in a group of its own, under its own heading (not under the fuzzy heading). Exact folders still to settle with him before building.
   - *Homebrew's download* (`~/Library/Caches/Homebrew/downloads/<hash>--<file>` and its link in `~/Library/Caches/Homebrew/Cask/`): offered separately, at the end, after the uninstall, for the Trash. He waits with `brew cleanup` until he has dry-run tested this on the real Vivaldi download. Fixes go the usual way (code → tests → danger check → his dry-runs → commit); real paths from the reports become regression tests. Weak spots to check (expectations, not proof): the fixed folder list, one level deep (`/Users/Shared`, CLI links in `/usr/local/bin`, plug-in folders, deeper nests like Zen's `Caches/Mozilla/updates/…`); dotfiles aren't searched for a plain `.app`; folders named after the maker (`Mozilla`, `Google`); files a `.pkg` postinstall script creates (not in `pkgutil --files`); state that isn't a file (login items, keychain, system extensions).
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
