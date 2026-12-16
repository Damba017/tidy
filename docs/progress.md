# Progress

Read this first, every session. Update it in max 5 lines after each completed plan step. When a phase is done, condense its entries to one summary line. Full history: `docs/history.md`.

## Last step

2026-12-16 (fix after phase 12, committed): `othersClaim`: another app's shorter bundle ID now claims what only looks like this app's (name, fuzzy, a zap-list item not named after it, a helper's file); the longer-ID rule stays for this app's own bundle ID and prefix matches (Canary, AppBeta tests unchanged). Same rule in `find`, `ZapList` and `Helpers`. 195 tests. Claude's dry-runs: URL Handler now only itself + `claude-cli-nodejs` and `claude-hostloop-plugins` (fuzzy, no bundle ID); Chrome unchanged; Damba checked both in his Terminal. Danger check: it only adds a reason to leave something out, so taydic can only offer less, never another app's file.

2026-12-16 (phase 12, built and committed): `Helpers.swift`: the programs inside an app by the same maker (Chrome → GoogleUpdater, GoogleSoftwareUpdate), their files by bundle ID, exact name and the entry in the maker's folder; label `helper`, unticked, own block after the dotfiles; in `uninstall` and the brew flow (read before `brew uninstall`). "Kept" line only when there were files (his choice: Claude iOS Sim has none). 194 tests. Claude's `uninstall chrome --dry-run`: the 4 updater items in the helpers block, Keystone's 2 stay in the zap block, nothing else new; a fake app `com.google.TidyFake` in `/tmp/tidy-test` showed the Kept line (Chrome as same maker). Trash untouched. Damba's dry-runs: `chrome` as expected, `utm` (3 QEMUHelper items, unticked; their own block in the plan), `claude` (nothing new; asks Claude or Claude Code URL Handler, as he wants).

Danger check: another app's files? Same maker only, nothing at all when another app of that maker is installed or running; bundle ID and exact names only (no fuzzy, no generic names), the other-app rule, never Apple, only the helper's entry in a real (not linked) maker's folder, denylist in `merge`, the plan and before each move; all unticked and asked separately. `bootout`: only for an approved plist directly in a LaunchAgents folder, named after the helper's bundle ID (or a prefix of it). Walk: 12 deep, no symlinks, Apple's apps not walked (Chrome 347 folders, the dry-run 1.4 s with brew). `leftovers` and `junk` don't use it.

2026-12-16 (night, last): phase 11 closed. Docs committed (`ed75fbd`: Obsidian and Chrome results, the helpers spec in `docs/goal.md`, phase 12 in `docs/plan.md`, Cleanup is now phase 13). Installed as **1.3.0** (his choice; phase 11's fixes), 178 tests, checked with `cmp` and `--version`, pushed.

2026-11-02 (night): his Zen uninstall missed `~/Library/Caches/Mozilla/updates/Applications/Zen` (four levels deep; the cask's zap list has it). Now, when the answer to `--zap` is No (and in `--dry-run`), the brew flow reads the cask's zap list (`ZapList.swift`) and offers what exists: sure only in a Library folder and named after the app, the rest asked separately with the fuzzy ones; no `rmdir` (his choice). 146 tests. Damba tested the dry-runs: `zen` (the Mozilla folder, noted), `vscodium` (`com.vscodium.sfl4` ticked, `~/.vscode-oss` 327 MB asked separately). Committed (`f0534fa`), installed as **1.2.0** (his choice), checked with `cmp` and `--version`, pushed. His real `uninstall zen` with it worked: 5 moved, the Mozilla folder too. Small gap: without Full Disk Access, zap paths in protected folders are silently not found.

2026-11-02 (later): `leftovers mozilla` offered `/Library/Application Support/Mozilla`, which is macOS's (Apple Passwords for Firefox, from its data template). The denylist now refuses every path macOS's data template installed (`pkgutil --files com.apple.files.data-template`, read once). 138 tests. Damba tested it (`leftovers mozilla` finds nothing now) and removed the empty Chrome and Spotify download folders. Committed (`e2d150b`), installed as **1.1.3** (his choice), checked with `cmp` and `--version`, pushed.

2026-11-02: after his real Helium uninstall, leftovers are also searched in `~/Library/Caches/com.apple.nsurlsessiond/Downloads` (one folder per app, by bundle ID; rules of `T`/`C`), and that folder is a standard folder in the denylist. `X` and `0` stay alone (his choice; see `docs/history.md`). 137 tests. Damba tested it: `leftovers helium` (fuzzy) and a real `uninstall helium` (5 moved, the new folder too; only `X` left). Committed, installed as **1.1.2** (his choice), checked with `cmp` and `--version`, pushed.

## Next step

Phase 12's rest (`docs/plan.md`, "His test, then the real thing", step 5 on): his real `~/tidy/.build/release/taydic uninstall chrome` (`--zap` No), `~/tidy/scripts/snap.sh gone google-chrome`, Claude runs `scripts/report.sh google-chrome`, he checks Login Items & Extensions; then install (ask the version), push when he asks, condense, `/clear`. `/tmp/tidy-lab/google-chrome` holds `before` and `after` (gone after a restart).

## Open issues

- Bottles of formulae leave their download in Homebrew's cache too (link in the cache root + `_bottle_manifest`): add to `BrewDownload` once a real bottle is in his cache to check against (`docs/plan.md`, phase 11 step 4).

- `taydic junk` "Large & old" judges packages (`.app`, `.photoslibrary`, …) of 100 MB–1 GB by access time, which any read of the folder resets (also `taydic junk` itself, and the test lab). Possible fix: Spotlight's "last opened". His call, later.
- Left open on purpose: #8 of the final review (`taydic uninstall Foo.app` by name says "Nothing matches"), spotting protected app containers before the move, grouping the review list per folder, a license.
- `launchctl bootout` in the user domain ran for real (found 2026-12-16 in the log): taydic calls it before every plist it moves from `~/Library/LaunchAgents`, and it moved Google's (2026-11-02, 11-28, 12-12); the result isn't logged, so whether a job was loaded is unknown. Never run for real yet: the system domain (with sudo). Watch the first time. (`brew uninstall --cask` ran for real on 2026-11-02, Helium, and 2026-12-16, Vivaldi: worked.)

## Current state

taydic **1.3.0** (1.2.0 plus recent-documents lists, dotfiles, a cask's download) is installed as `~/.local/bin/taydic` (in his PATH). 178 tests. His Terminal has Full Disk Access since 2026-10-19; the Claude app doesn't.

## Finished phases (one line each)

- 0–7: package, safety core, `disk`, `uninstall` for apps and Homebrew, `junk`, main menu, first install.
- 8: two full code reviews (22 findings, fixed except the ones Damba left), rename to `taydic`, installed 0.2.0, first real uninstalls (AppCleaner, DuckDuckGo).
- 9: `taydic leftovers <name>` + menu option 4, installed as 0.3.0.
- 10: Roblox-test fixes (`~/Library` and temp/cache folders as strict locations, bundle ID prefix, privacy reset), orphans in the cache folder; installed as 1.0.0 and 1.1.0.
- 11: test lab (2026-12-12 to 12-16): `scripts/snap.sh` (read-only snapshots, reviewed by an independent agent) and `scripts/report.sh`; CotEditor, Vivaldi, Obsidian and Chrome measured. Fixes: recent-documents lists, dotfiles outside `~/Library`, a cask's download. Obsidian then scored 8 of 8. Chrome's updater → phase 12. Installed as 1.3.0. Details: `docs/history.md`.
