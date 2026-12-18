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

## Phase 11 — Test lab: what apps really create (done ✅ 2026-12-16)

Done: steps 1–4 and the apps CotEditor, Vivaldi, Obsidian, Chrome; installed as 1.3.0. Kept here because `scripts/snap.sh` and `scripts/report.sh` still follow these rules; Chrome's real uninstall and `gone` are part of phase 12.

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
3. **One app per installation type.** Damba picks the apps and downloads them himself (one he wants anyway is fine). Suggested types: Electron app (ShipIt updater), Chromium browser, sandboxed App Store app, Homebrew cask (its zap list vs what's really there), app with a login item, game or launcher. No `.pkg` installer (Damba, 2026-12-16: he never installs them, so Zoom is out). Only apps he doesn't have now (old leftovers would muddy the result). Done: CotEditor, Vivaldi (2026-12-16). Obsidian comes after the fixes of step 4, as a check (his call). **His pick (2026-12-16):** Obsidian (Electron, .dmg he downloads), Vivaldi via `brew install --cask vivaldi`, which he runs himself (Chromium browser and cask in one), CotEditor (App Store, a plain text editor; he swapped it in for Amphetamine, 2026-12-16: he wanted something simple, and Amphetamine felt like it might clash with `caffeinate`, though power assertions don't clash). Not: Discord (installed), Chrome (installed and removed often for the Claude extension), Steam (he doesn't game on this Mac), Rectangle/Stats (Vivaldi covers the cask). Found while checking (read-only): `~/Library/Application Support/{Arc,BraveSoftware/Brave-Browser,Chromium,com.operasoftware.Opera,Microsoft Edge,Vivaldi}` hold only `NativeMessagingHosts/com.anthropic.claude_code_browser_extension.json`, written by Claude Code on 2026-11-11 for every Chromium browser it knows, installed or not. Not browser leftovers. Watch what taydic offers for Vivaldi's folder, with another app's file in it. Per app: `before` → install, open, use, quit → `after` → `report` → `taydic uninstall <name> --dry-run` → list what taydic misses, and what it offers that isn't the app's.
4. **Fixes:** per gap Damba decides: fix or leave. Built, dry-run tested by him and committed 2026-12-16 (spec: `docs/goal.md`). **His decisions (2026-12-16, after CotEditor and Vivaldi; details in `docs/history.md`):**
   - *Recent-documents list* (`~/Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments/<bundle id, lower case>.sfl4`): checked read-only (2026-12-16): safe to move. His own files, no flags, readable without Full Disk Access; no process keeps them open (`lsof`); `sharedfilelistd` writes a new file each time; macOS never removes them (Deezer's and Spotify's helper's since May, Word, PowerPoint, CotEditor: all apps that are gone). Worst case one comes back, harmless. taydic never stops `sharedfilelistd`. Built: searched like the temp folders (bundle ID ticked; in `leftovers` fuzzy, asked separately). The shared lists (`RecentApplications`, `RecentDocuments`) stay.
   - *iCloud registration* (`CloudDocs/session/containers/iCloud.<bundle id>`) and *Biome* (`~/Library/Biome/…/sourceIdentifier=<bundle id>`): leave them (macOS's internal databases).
   - *Dotfiles outside `~/Library`* (Vivaldi's `~/.local/share/.vivaldi_reporting_data`): settled 2026-12-16: direct children of `~` (dot-names only), `~/.config`, `~/.cache`, `~/.local/share`, `~/.local/state`, with the app's name as a whole word. Unticked, label `dotfile`, their own block and their own `y/o/N` question in the plan, like fuzzy ("very important", his words; if it proves clean we may drop or soften that later). The exact ones of the brew flow and `leftovers` (`~/.config/<name>`, …) stay as they are, ticked. `~/.claude` can show up for Claude.app: he watches for it himself.
   - *Homebrew's download* (`~/Library/Caches/Homebrew/downloads/<hash>--<file>` and its link in `~/Library/Caches/Homebrew/Cask/`): offered separately, at the end, after the uninstall, for the Trash, with its own `y/N`; in the brew flow **and** in `taydic leftovers <name>` (so he can dry-run test it on the real Vivaldi download). Casks only for now (2026-12-16): bottles of formulae leave the same (in `downloads/`, a link in the cache root, a `<name>_bottle_manifest--<version>`; read in Homebrew's code), later as a small step of its own once a real bottle is in his cache to check against. A plain `brew cleanup` keeps it until a newer version or 120 days (`cleanup.rb`); `brew cleanup -s` removes it. He waits with `brew cleanup` until he has dry-run tested this on the real Vivaldi download. Fixes go the usual way (code → tests → danger check → his dry-runs → commit); real paths from the reports become regression tests. Weak spots to check (expectations, not proof): the fixed folder list, one level deep (`/Users/Shared`, CLI links in `/usr/local/bin`, plug-in folders, deeper nests like Zen's `Caches/Mozilla/updates/…`); dotfiles aren't searched for a plain `.app`; folders named after the maker (`Mozilla`, `Google`); files a `.pkg` postinstall script creates (not in `pkgutil --files`); state that isn't a file (login items, keychain, system extensions).
   - **After Obsidian and Chrome (2026-12-16):** Obsidian (`.dmg`, the check of the fixes above) scored 8 of 8 with nothing extra. Chrome (`brew install --cask google-chrome`, label `google-chrome`, after he cleared the old Google leftovers with `taydic leftovers google`) showed the gap: Google's updater, which Chrome carries inside itself, with a launch agent. His choices: *helpers inside the app* (spec in `docs/goal.md`, under `uninstall`), asked separately, and Chrome stays installed until it's built and he has dry-run it on the real Chrome; then his real uninstall, `gone`, and a look at Login Items in System Settings.
5. **Real uninstall** with taydic when he wants, then `gone` + `report`: what's left is the score.

Not in the first version: keychain items (`security dump-keychain`) and login items (`sfltool dumpbtm`). First find out with Damba whether they open a dialog or need root; never sudo from the agent. Live per-process tracing (`fs_usage`, `eslogger`) needs root: only if the noise is too much, and only run by Damba himself.

## Phase 12 — Helpers inside the app (done ✅ 2026-12-16)

Done: `Helpers.swift` (the programs inside an app by the same maker, like Chrome's GoogleUpdater, and their files outside it), in `uninstall` and the brew flow; then a fix of the other-app rule (Claude Code URL Handler got Claude.app's own files as fuzzy matches). His real Chrome uninstall left only what's left on purpose. Installed as 2.0.0. Spec: `docs/goal.md` ("Helpers inside the app"); the why, his choices and the real run: `docs/history.md`.

For later: an app's own folder inside a maker's folder for a non-brew install (now phase 15). Login items via `sfltool dumpbtm`: dropped (his call, 2026-12-18; see "Not planned"). Left on purpose: `RLZ` and the empty maker folders (no `rmdir`), Chromium's `X/…code_sign_clone`.

## Phase 13 — Bottles in Homebrew's cache (done ✅ 2026-12-18)

Done: `BrewDownload.formula` (a formula's bottle and manifest in Homebrew's cache folder, every version, rebuilt bottles too), offered at the end of the brew flow for a formula and in `leftovers` (cask and formula in one plan); a file shared with another link stays (compared by inode). His real `leftovers fastfetch` moved its 4 cache items. Installed as 2.1.0. Spec: `docs/goal.md` ("A formula's bottle"); the why, his choices and the real run: `docs/history.md`.

Not in it, on purpose: source downloads (`<name>--<version>.tar.gz`) and `--git` checkouts; the dependencies `brew uninstall` autoremoves (open issue in `docs/progress.md`).

## Phase 14 — Dependencies brew autoremoves (built 2026-12-18; his dry-runs next)

Planned 2026-12-18 (his yes: "that has to be done too, as a phase of its own"). `brew uninstall` also removes formulae nothing needs any more (`yyjson` went with fastfetch); taydic doesn't say so beforehand, and doesn't offer their leftovers or bottles.

- Model and effort: his choice at the start. Plan mode: not needed once the questions below are answered.
- Read first: `Sources/TidyCore/BrewFlow.swift`, `Brew.swift`, `BrewDownload.swift`.

**What brew does** (read in Homebrew's own code, 2026-12-18: `cmd/uninstall.rb`, `Cleanup.autoremove` in `cleanup.rb`; not tried yet):
- After every `brew uninstall` (formula **and** cask), unless `HOMEBREW_NO_AUTOREMOVE` is set, brew removes **every** formula that was installed as a dependency and that nothing installed needs any more, also ones that were already unneeded before this uninstall. It prints `==> Autoremoving N unneeded formulae:` and the names.
- `brew uninstall --dry-run <name>` (`-n`) shows `==> Would autoremove N unneeded formulae:` and the names, and removes nothing (to check first that it really writes nothing, e.g. with `ls -la` of `/opt/homebrew/Cellar` and `var/homebrew` before and after, before using it as a read-only query).

**His answers (2026-12-18; model: Opus 5.5, his choice):**
1. Say it before the "Uninstall … (via brew)?" question ("brew will also remove: yyjson"), from `brew uninstall --dry-run`; also in taydic's own `--dry-run`.
2. Always let brew remove them: no way to keep them ("the last thing I want is to keep them by accident and then fish them out").
3. Per removed formula: its bottles (`BrewDownload.formula`) and its exact dotfiles only (`Leftovers.dotfiles(for:)`: `~/.config/<name>`, `~/.cache/<name>`, `~/.local/share/<name>`, `~/.local/state/<name>`, `~/.<name>`, `~/.<name>rc`); no `~/Library` search, no fuzzy (short, generic names). What macOS's own tool of that name uses stays, as it does now ("important: keep it exactly as it is"). After the package's own leftovers and download: one plan with all their dotfiles as a doubtful block (`y = all · o = one by one · N = none`), then one `y/N` for all their bottles. Not per formula (too many with ffmpeg). `--dry-run` shows both lists, without asking.
4. What was really removed: `brew list --formula` before and after (not brew's wording).
5. Formulae that were already unneeded before (brew autoremoves them too): treated the same.

**The read-only check** (2026-12-18, his OK): `brew uninstall --dry-run ffmpeg` printed `Would uninstall ffmpeg 9.1_1`, its files, then `==> Would autoremove 11 unneeded formulae:` and one name per line (dav1d … x265), exit 0, nothing on stderr. `ls -laT` before/after of `Cellar`, `var/homebrew`, `var/homebrew/linked`, `bin`, `opt`, `~/Library/Caches/Homebrew`: only change, two new empty lock files in `/opt/homebrew/var/homebrew/locks` (`ffmpeg.formula.lock`, `ffmpeg@9.formula.lock`; 108 such files from earlier brew commands were there already).

**Then:** code, tests on fixtures (`FakeBrew` gives the dry-run output and the list before/after), docs (`docs/goal.md` brew flow, `README.md`), his dry-runs.

## Phase 15 — An app's folder inside its maker's folder (not started)

Planned 2026-12-18 (his yes, on one condition: looking into the maker's folder must not break the other logic). A Chrome from a `.dmg` keeps its profile in `~/Library/Application Support/Google/Chrome` (bookmarks, history, extensions; often hundreds of MB): two levels deep, in a folder named after the maker, so `uninstall` misses it. Via brew the cask's zap list has it.

- Model and effort: his choice at the start. Read first: `Leftovers.swift` (locations, names, the strict rules), `Helpers.swift` (same maker), `ZapList.swift`.
- **Idea:** in the `~/Library` locations (`Application Support`, `Caches`, `Logs`, …), the folder named after the app's maker (from its bundle ID: `com.google.Chrome` → `Google`), and in it the folder named exactly after the app (`Chrome`). Only that inner folder is ever offered.
- **His condition:** nothing else changes. Every existing test stays green unchanged; the new paths only come on top; the maker's folder itself is never offered (Google Drive and Google's updater live in it too), nor anything else in it.

**Questions for him at the start** (don't guess):
1. Which names count inside the maker's folder: only the app's exact names (`Chrome`: to check which of taydic's names for Google Chrome that is), or also ones with a version (JetBrains: `JetBrains/IntelliJIdea2025.1`)?
2. Ticked like an exact name match, or unticked and asked separately?
3. Only `uninstall` (an app with a bundle ID), or `leftovers <name>` too (no bundle ID there, so no maker to go by)?
4. Another installed app of the same maker with a name like it (Chrome next to Chrome Canary, `Google/Chrome Canary`): the existing other-app rules, or stricter?

**Then:** code, tests on fixtures (`Google/` with `Chrome`, `Chrome Canary`, `Drive`, `GoogleUpdater`; a maker folder with nothing of the app; a maker without a folder), docs (`docs/goal.md`, `README.md`), his dry-runs (`taydic uninstall` of an app from a `.dmg` that does this, if he has one).

## Phase 16 — Cleanup (not started)

Only when Damba says the project is finished or abandoned.

- Model: not chosen yet (no `/model` list was given for this project; pick when the phase starts).
- Effort: low. Plan mode: not needed.
- Remove dev-only tools listed in docs/tools.md. Ask per tool if it's still needed to run the project. First give the user the full list of commands and explain what each command and flag does. Run nothing until he approves.

## Not planned (left open on purpose)

Nothing else is planned. Left open: #8 of the final review (`taydic uninstall Foo.app` by name says "Nothing matches"; he never types it), spotting protected app containers before the move (with Full Disk Access it doesn't happen to him), grouping the review list per folder too (the full paths help choosing), a license.

Out of scope (his call): the Dock item (Roblox put itself in his Dock; taydic leaves `com.apple.dock` alone), login items (`sfltool` showed nothing left; and 2026-12-18, again his call: not useful as long as macOS cleans them up itself, as it did with GoogleUpdater after the Chrome uninstall).
