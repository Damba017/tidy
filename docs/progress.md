# Progress

Read this first, every session. Update it in max 5 lines after each completed plan step. When a phase is done, condense its entries to one summary line. Full history: `docs/history.md`.

## Last step

2026-12-16 (night, latest): phase 11, Chrome (cask, label `google-chrome`). First he cleared the old Google leftovers with `taydic leftovers google` (805 MB updater + its launch agent, missed in his 2026-12-12 uninstall). Dry-run of `uninstall chrome` (mine, release build): everything but Google's updater (`GoogleUpdater.app` inside Chrome: launch agent, `Application Support/Google/GoogleUpdater`, Caches, HTTPStorages). His choices: *helpers inside the app*, asked separately, Chrome stays installed until it's built. Spec written in `docs/goal.md` (not built yet).

2026-12-16 (night, later): phase 11, Obsidian (Electron, .dmg) as the check of step 4: the lab saw 8 things of its own; `uninstall obsidian --dry-run` (release build) offered all 8 ticked (the new `.sfl4` too) and nothing else (not his vault `~/vaultobsidian`, not CloudDocs). His real uninstall: 8 items, 564 MB to the Trash, privacy reset. `gone`: only CloudDocs (left on purpose), his vault and `.dmg`. Details: `docs/history.md`.

2026-12-16 (night): phase 11, step 4 built and committed. `.sfl4` checked read-only: safe (no program keeps it open, macOS never removes one). His choices: dotfiles in `~` too (dot-names) + `~/.config`, `~/.cache`, `~/.local/share`, `~/.local/state`, whole word, unticked, block and question of their own; cask download in the brew flow and `leftovers`; bottles later. Built: recent-documents lists searched like `T`/`C`; `RemovalPlan` holds several doubtful blocks; `Leftovers.dotfileMatches`; `BrewDownload.swift`. 178 tests. Dry-runs (his and mine): `leftovers vivaldi` finds the dotfile and the 235 MB download, `coteditor` and `deezer` their `.sfl4` (fuzzy), `deezer` also `~/.config/deezer-desktop` in a dotfile block of its own; a fixture `Zed.app` finds `~/.config/zed`. Trash untouched.

2026-12-16 (evening, later): phase 11, step 3, Vivaldi (cask): taydic found 13 of 15; missed `~/.local/share/.vivaldi_reporting_data` and Homebrew's 224 MB download (both still there after his real uninstall; `brew uninstall --cask` worked). Report: Homebrew self-update is noise, app-named folders that existed fold to `+N`, Spotlight jobs counted. 163 tests. Committed. His decisions on the gaps: `docs/plan.md`, step 4.

2026-12-16 (evening): phase 11, step 3, first app: CotEditor (App Store). taydic found 4 of its 8 things and nothing else; still there after his real uninstall: its recent-documents `.sfl4`, its iCloud registration (CloudDocs) and its Biome folder (details: `docs/history.md`). Report tuned: the app's name beats noise rules; App Store, shell and `swift test` noise. 163 tests. Committed. Gaps decided after Vivaldi (his call).

2026-12-16 (later): phase 11, step 2 built: `scripts/report.sh <label>` (his choices: a separate script that writes nothing, output to the terminal only; Claude may run it for real; Claude, Claude Code and macshot count as noise). Folds new paths per new folder with count and `du` size, app vs noise (prefixes tuned on the baseline), went, changed, launchd/pkgs/sysext, and "still there" once `gone` exists. `ReportScriptTests`: fixture runs, writes nothing, text rules with a test of the test (56 lines). 163 tests. On his baseline, run by me and by him: "Probably the app: nothing" everywhere. Committed.

2026-12-16: Damba's baseline (`before`/`after baseline`, 5 min apart): 14 s and 25 s, 669k paths, 80 MB a snapshot, the same 25 unreadable Apple folders both times (none in his home: Full Disk Access works). In 5 min: 91 new, 23 gone, 163 changed paths: macOS (CoreSpotlight, Biome, IdentityServices, `com.apple.*` prefs) and the apps he used (Claude desktop, Claude Code, macshot). No new launchd labels, pkgs or system extensions. Apps for step 3 picked: Amphetamine, Obsidian, Vivaldi (cask). Step 1 committed.

2026-12-12 (later): phase 11, step 1 built (Opus 5.5): `scripts/snap.sh before|after|gone <label>` (bash, read-only, no `rm` even as text, no Homebrew) + `SnapScriptTests` (allowlist text rules with a test of the test, fixture runs). Reviewed via Claude chat and by an independent agent (~157k tokens, 15 min: only for things like this); everything found is fixed. 155 tests. Why and details: `docs/history.md`.

2026-12-12: planned phase 11, the test lab (`docs/plan.md`): a read-only script (`scripts/snap.sh`) lists what an app creates, and we compare that with `taydic uninstall --dry-run`. Cleanup is now phase 12. His "Show app's files" idea (a read-only `taydic files <name>`) can wait (his call).

2026-11-02 (night): his Zen uninstall missed `~/Library/Caches/Mozilla/updates/Applications/Zen` (four levels deep; the cask's zap list has it). Now, when the answer to `--zap` is No (and in `--dry-run`), the brew flow reads the cask's zap list (`ZapList.swift`) and offers what exists: sure only in a Library folder and named after the app, the rest asked separately with the fuzzy ones; no `rmdir` (his choice). 146 tests. Damba tested the dry-runs: `zen` (the Mozilla folder, noted), `vscodium` (`com.vscodium.sfl4` ticked, `~/.vscode-oss` 327 MB asked separately). Committed (`f0534fa`), installed as **1.2.0** (his choice), checked with `cmp` and `--version`, pushed. His real `uninstall zen` with it worked: 5 moved, the Mozilla folder too. Small gap: without Full Disk Access, zap paths in protected folders are silently not found.

2026-11-02 (later): `leftovers mozilla` offered `/Library/Application Support/Mozilla`, which is macOS's (Apple Passwords for Firefox, from its data template). The denylist now refuses every path macOS's data template installed (`pkgutil --files com.apple.files.data-template`, read once). 138 tests. Damba tested it (`leftovers mozilla` finds nothing now) and removed the empty Chrome and Spotify download folders. Committed (`e2d150b`), installed as **1.1.3** (his choice), checked with `cmp` and `--version`, pushed.

2026-11-02: after his real Helium uninstall, leftovers are also searched in `~/Library/Caches/com.apple.nsurlsessiond/Downloads` (one folder per app, by bundle ID; rules of `T`/`C`), and that folder is a standard folder in the denylist. `X` and `0` stay alone (his choice; see `docs/history.md`). 137 tests. Damba tested it: `leftovers helium` (fuzzy) and a real `uninstall helium` (5 moved, the new folder too; only `X` left). Committed, installed as **1.1.2** (his choice), checked with `cmp` and `--version`, pushed.

## Next step

Close phase 11 (his call, 2026-12-16: the helpers fix becomes phase 12 of its own, `docs/plan.md`): commit the docs, install phase 11's fixes (ask the version, 1.3.0 proposed), push if he asks, condense phase 11 to one line, remind him of `/clear`. Then phase 12 in a new session: helpers inside the app (spec: `docs/goal.md`; why, state, build plan, tests, his test: `docs/plan.md`). Chrome stays installed until then.

## Open issues

- Bottles of formulae leave their download in Homebrew's cache too (link in the cache root + `_bottle_manifest`): add to `BrewDownload` once a real bottle is in his cache to check against (`docs/plan.md`, step 4).

- `taydic junk` "Large & old" judges packages (`.app`, `.photoslibrary`, …) of 100 MB–1 GB by access time, which any read of the folder resets (also `taydic junk` itself, and the test lab). Possible fix: Spotlight's "last opened". His call, later.
- Left open on purpose: #8 of the final review (`taydic uninstall Foo.app` by name says "Nothing matches"), spotting protected app containers before the move, grouping the review list per folder, a license.
- `launchctl bootout` in the user domain ran for real (found 2026-12-16 in the log): taydic calls it before every plist it moves from `~/Library/LaunchAgents`, and it moved Google's (2026-11-02, 11-28, 12-12); the result isn't logged, so whether a job was loaded is unknown. Never run for real yet: the system domain (with sudo). Watch the first time. (`brew uninstall --cask` ran for real on 2026-11-02, Helium, and 2026-12-16, Vivaldi: worked.)

## Current state

taydic **1.2.0** (1.1.3 plus the cask's zap list in the brew flow) is installed as `~/.local/bin/taydic` (in his PATH). 146 tests. His Terminal has Full Disk Access since 2026-10-19; the Claude app doesn't.

## Finished phases (one line each)

- 0–7: package, safety core, `disk`, `uninstall` for apps and Homebrew, `junk`, main menu, first install.
- 8: two full code reviews (22 findings, fixed except the ones Damba left), rename to `taydic`, installed 0.2.0, first real uninstalls (AppCleaner, DuckDuckGo).
- 9: `taydic leftovers <name>` + menu option 4, installed as 0.3.0.
- 10: Roblox-test fixes (`~/Library` and temp/cache folders as strict locations, bundle ID prefix, privacy reset), orphans in the cache folder; installed as 1.0.0 and 1.1.0.
