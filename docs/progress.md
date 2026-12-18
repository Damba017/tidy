# Progress

Read this first, every session. Update it in max 5 lines after each completed plan step. When a phase is done, condense its entries to one summary line. Full history: `docs/history.md`.

## Last step

2026-12-18 (later): phase 13 built and committed (`aa3ea61`). `BrewDownload.formula`: a formula's bottle and manifest in Homebrew's cache folder (two links per version + their files in `downloads/`; rebuilt bottles `.bottle.1.tar.gz` too, his choice, from Homebrew's `bottle.rb`). Offered at the end of the brew flow for a formula, and in `leftovers` (cask and formula in one plan); a shared file is now compared by inode. 207 tests. Dry-runs `leftovers fastfetch` and `uninstall uv` OK; the real `leftovers fastfetch` (by the agent, his exception, `scripts/answer_once.py`): 4 moved, config kept.

2026-12-18: every `launchctl bootout` is now logged and shown under the plist (exit status + launchctl's first line; the log has the whole message). His tests: a fixture plist and his real `uninstall google-chrome`: both exit 5 = not loaded. 200 tests. Committed (`5f10d35`), not installed or pushed yet. Then his `brew upgrade` (6 bottles in the cache) and `uninstall fastfetch` (brew kept its bottle: the test case for phase 13). Details: `docs/history.md`, `docs/plan.md` phase 13.

2026-12-16 (evening): phase 12 closed. Built, his dry-runs, his real Chrome uninstall (clean: only what's left on purpose stayed, GoogleUpdater gone from Login Items), then a fix of the other-app rule. Committed (`e69febf`, `63bb31e`). Installed as **2.0.0** (his choice), 195 tests, checked with `cmp` and `--version`, pushed. Details: `docs/history.md`.

2026-12-16 (night, last): phase 11 closed. Docs committed (`ed75fbd`: Obsidian and Chrome results, the helpers spec in `docs/goal.md`, phase 12 in `docs/plan.md`, Cleanup is now phase 13). Installed as **1.3.0** (his choice; phase 11's fixes), 178 tests, checked with `cmp` and `--version`, pushed.

2026-11-02 (night): his Zen uninstall missed `~/Library/Caches/Mozilla/updates/Applications/Zen` (four levels deep; the cask's zap list has it). Now, when the answer to `--zap` is No (and in `--dry-run`), the brew flow reads the cask's zap list (`ZapList.swift`) and offers what exists: sure only in a Library folder and named after the app, the rest asked separately with the fuzzy ones; no `rmdir` (his choice). 146 tests. Damba tested the dry-runs: `zen` (the Mozilla folder, noted), `vscodium` (`com.vscodium.sfl4` ticked, `~/.vscode-oss` 327 MB asked separately). Committed (`f0534fa`), installed as **1.2.0** (his choice), checked with `cmp` and `--version`, pushed. His real `uninstall zen` with it worked: 5 moved, the Mozilla folder too. Small gap: without Full Disk Access, zap paths in protected folders are silently not found.

2026-11-02 (later): `leftovers mozilla` offered `/Library/Application Support/Mozilla`, which is macOS's (Apple Passwords for Firefox, from its data template). The denylist now refuses every path macOS's data template installed (`pkgutil --files com.apple.files.data-template`, read once). 138 tests. Damba tested it (`leftovers mozilla` finds nothing now) and removed the empty Chrome and Spotify download folders. Committed (`e2d150b`), installed as **1.1.3** (his choice), checked with `cmp` and `--version`, pushed.

2026-11-02: after his real Helium uninstall, leftovers are also searched in `~/Library/Caches/com.apple.nsurlsessiond/Downloads` (one folder per app, by bundle ID; rules of `T`/`C`), and that folder is a standard folder in the denylist. `X` and `0` stay alone (his choice; see `docs/history.md`). 137 tests. Damba tested it: `leftovers helium` (fuzzy) and a real `uninstall helium` (5 moved, the new folder too; only `X` left). Committed, installed as **1.1.2** (his choice), checked with `cmp` and `--version`, pushed.

## Next step

Phase 13: committed and pushed (`aa3ea61`, `e856cd6`, with `5f10d35`); not installed yet (2.0.0 is; 2.1.0 proposed): install when he says, then close the phase (`5f10d35` isn't installed or pushed either). Phase 14 (Cleanup) only when he says the project is finished or abandoned.

## Open issues

- `brew uninstall` of a formula also autoremoves dependencies nothing else needs (`yyjson` went with fastfetch, 2026-12-18); taydic doesn't mention them or search their leftovers. His call, later.

- `taydic junk` "Large & old" judges packages (`.app`, `.photoslibrary`, …) of 100 MB–1 GB by access time, which any read of the folder resets (also `taydic junk` itself, and the test lab). Possible fix: Spotlight's "last opened". His call, later.
- Left open on purpose: #8 of the final review (`taydic uninstall Foo.app` by name says "Nothing matches"), spotting protected app containers before the move, grouping the review list per folder, a license.
- `launchctl bootout` in the user domain ran for real (found 2026-12-16 in the log): taydic calls it before every plist it moves from `~/Library/LaunchAgents`, and it moved Google's (2026-11-02, 11-28, 12-12, and 12-16 via the helpers block). Since 2026-12-18 the result is logged; what each exit status means is still to be learned from a real run. Never run for real yet: the system domain (with sudo). Watch the first time. (`brew uninstall --cask` ran for real on 2026-11-02, Helium, and 2026-12-16, Vivaldi: worked.)

## Current state

taydic **2.0.0** (1.3.0 plus the files of an app's helpers and the other-app rule fix) is installed as `~/.local/bin/taydic` (in his PATH). 195 tests. His Terminal has Full Disk Access since 2026-10-19; the Claude app doesn't.

## Finished phases (one line each)

- 0–7: package, safety core, `disk`, `uninstall` for apps and Homebrew, `junk`, main menu, first install.
- 8: two full code reviews (22 findings, fixed except the ones Damba left), rename to `taydic`, installed 0.2.0, first real uninstalls (AppCleaner, DuckDuckGo).
- 9: `taydic leftovers <name>` + menu option 4, installed as 0.3.0.
- 10: Roblox-test fixes (`~/Library` and temp/cache folders as strict locations, bundle ID prefix, privacy reset), orphans in the cache folder; installed as 1.0.0 and 1.1.0.
- 11: test lab (2026-12-12 to 12-16): `scripts/snap.sh` (read-only snapshots, reviewed by an independent agent) and `scripts/report.sh`; CotEditor, Vivaldi, Obsidian and Chrome measured. Fixes: recent-documents lists, dotfiles outside `~/Library`, a cask's download. Obsidian then scored 8 of 8. Chrome's updater → phase 12. Installed as 1.3.0. Details: `docs/history.md`.
- 12: helpers inside the app (2026-12-16): `Helpers.swift` (Chrome's GoogleUpdater and the like, same maker only, unticked, own block), a fix of the other-app rule (Claude Code URL Handler vs Claude.app); his real Chrome uninstall left only what's left on purpose. Installed as 2.0.0. Details: `docs/history.md`.
