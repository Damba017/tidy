# Progress

Read this first, every session. Update it in max 5 lines after each completed plan step. When a phase is done, condense its entries to one summary line. Full history: `docs/history.md`.

## Last step

2026-12-20 (night): for Kruimel, `Remover.execute` moves a ticked app first, and when it stays, the rest of that plan is skipped with a reason (dry run too). The plan names its apps (`RemovalPlan.apps`, set by `UninstallList`); junk plans and `Remover.run` unchanged. 276 tests, the old ones unchanged; 12 mistakes put in a copy, all caught (one only after an extra test). 16 dry runs and TUI screens the same as 2.5.0. Version stays 2.5.0: not installed, not pushed. Not tried for real: macOS refusing a move (only with a fake).

2026-12-20 (evening): phase 18 closed: what Kruimel needs from TidyCore (one line below; details in `docs/history.md`). 265 tests. Installed as **2.5.0** (his choice), checked with `cmp` and `--version`, pushed. `unknown` stays strict (his call): while brew doesn't answer, an app like Godot can't be uninstalled either.

2026-12-20 (later): phase 17 closed: the uninstall list and its plan come from TidyCore (one line below; details in `docs/history.md`). His dry runs of Telegram and UTM fine. 247 tests. Not installed: the command shows and does the same, so the version stays 2.4.0. Pushed.

2026-12-20: phase 16 closed: TidyCore ready for the GUI (one line below; details in `docs/history.md`). His dry runs and two real uninstalls fine. Then his extra rule: `execute` does nothing when a sure item in the plan needs sudo (never half an uninstall; taydic in Terminal does those). 238 tests. CLI and TUI compared with 2.3.0 again: the same. Installed as **2.4.0**, checked with `cmp` and `--version`, pushed.

2026-12-20: MIT license added (his choice): `LICENSE`, copyright name `Damba017` (his choice), and a License section in the README. No code changed, no new version.

2026-12-18 (late night): phase 15 closed. `uninstall` (and the brew flow, for a cask's app) also offers the app's folder in its maker's folder (`Application Support/Google/Chrome`), ticked. Agent's dry-runs of 7 apps: the same as 2.2.0; his: `whatsapp` the same, and with an empty `Application Support/hnc/Discord` he made (and removed) the new build showed only that on top. 219 tests. Installed as **2.3.0**, checked with `cmp` and `--version`, pushed. Details: `docs/history.md`.

2026-12-18 (night): phase 14 closed. Before the brew question taydic names what brew will autoremove; afterwards their exact dotfiles (one separate block) and bottles (one `y/N`). `sqlite` → `sqlite3` and `cups` → `lpoptions` count as macOS's own tools. His dry-runs (run by the agent on his request): ffmpeg and yt-dlp, fine. 213 tests. Installed as **2.2.0**, checked with `cmp` and `--version`, pushed. Details: `docs/history.md`.

2026-12-18 (evening): phase 13 closed, with the `launchctl bootout` logging before it (`5f10d35`). A formula's bottle and manifest in Homebrew's cache are offered like a cask's download (brew flow and `leftovers`). His dry-runs `leftovers fastfetch` and `uninstall uv`; the real `leftovers fastfetch` was run by the agent as his exception (`scripts/answer_once.py`, after his yes to the exact list): 4 moved, config kept. Local commits need no OK any more (his choice). Installed as **2.1.0**, 207 tests, checked with `cmp` and `--version`. Pushed up to `e856cd6`; the docs commits after it are local. Details: `docs/history.md`.

2026-12-16 (evening): phase 12 closed. Built, his dry-runs, his real Chrome uninstall (clean: only what's left on purpose stayed, GoogleUpdater gone from Login Items), then a fix of the other-app rule. Committed (`e69febf`, `63bb31e`). Installed as **2.0.0** (his choice), 195 tests, checked with `cmp` and `--version`, pushed. Details: `docs/history.md`.

2026-12-16 (night, last): phase 11 closed. Docs committed (`ed75fbd`: Obsidian and Chrome results, the helpers spec in `docs/goal.md`, phase 12 in `docs/plan.md`, Cleanup is now phase 13). Installed as **1.3.0** (his choice; phase 11's fixes), 178 tests, checked with `cmp` and `--version`, pushed.

2026-11-02 (night): his Zen uninstall missed `~/Library/Caches/Mozilla/updates/Applications/Zen` (four levels deep; the cask's zap list has it). Now, when the answer to `--zap` is No (and in `--dry-run`), the brew flow reads the cask's zap list (`ZapList.swift`) and offers what exists: sure only in a Library folder and named after the app, the rest asked separately with the fuzzy ones; no `rmdir` (his choice). 146 tests. Damba tested the dry-runs: `zen` (the Mozilla folder, noted), `vscodium` (`com.vscodium.sfl4` ticked, `~/.vscode-oss` 327 MB asked separately). Committed (`f0534fa`), installed as **1.2.0** (his choice), checked with `cmp` and `--version`, pushed. His real `uninstall zen` with it worked: 5 moved, the Mozilla folder too. Small gap: without Full Disk Access, zap paths in protected folders are silently not found.

2026-11-02 (later): `leftovers mozilla` offered `/Library/Application Support/Mozilla`, which is macOS's (Apple Passwords for Firefox, from its data template). The denylist now refuses every path macOS's data template installed (`pkgutil --files com.apple.files.data-template`, read once). 138 tests. Damba tested it (`leftovers mozilla` finds nothing now) and removed the empty Chrome and Spotify download folders. Committed (`e2d150b`), installed as **1.1.3** (his choice), checked with `cmp` and `--version`, pushed.

2026-11-02: after his real Helium uninstall, leftovers are also searched in `~/Library/Caches/com.apple.nsurlsessiond/Downloads` (one folder per app, by bundle ID; rules of `T`/`C`), and that folder is a standard folder in the denylist. `X` and `0` stay alone (his choice; see `docs/history.md`). 137 tests. Damba tested it: `leftovers helium` (fuzzy) and a real `uninstall helium` (5 moved, the new folder too; only `X` left). Committed, installed as **1.1.2** (his choice), checked with `cmp` and `--version`, pushed.

## Next step

Nothing planned here. The GUI (`~/tidy-gui`) can use `Candidates`, `UninstallList`, `JunkList` and `Remover.execute`; what has to change in its docs is in `docs/history.md` (phase 18). Phase 19 (Cleanup) only when he says the project is finished or abandoned.

## Open issues

- `taydic junk` "Large & old" judges packages (`.app`, `.photoslibrary`, …) of 100 MB–1 GB by access time, which any read of the folder resets (also `taydic junk` itself, and the test lab). Possible fix: Spotlight's "last opened". His call, later.
- Left open on purpose: #8 of the final review (`taydic uninstall Foo.app` by name says "Nothing matches"), spotting protected app containers before the move, grouping the review list per folder.
- `launchctl bootout` of a daemon (system domain, with sudo) never ran for real yet: watch the first time. The user domain is fine (his call, 2026-12-18): it ran with every Google launch agent taydic moved, and the real Chrome uninstall of 2026-12-18 went fine (exit 5 = not loaded, logged; exit 0 not seen yet, and a failed bootout never fails the move).

## Current state

taydic **2.5.0** (2.4.0 plus phases 17 and 18: `unknown` apps when brew doesn't answer, every app of a cask is the cask's; `UninstallList`, `JunkList` and `package` access for the GUI) is installed as `~/.local/bin/taydic` (in his PATH). 276 tests. His Terminal has Full Disk Access since 2026-10-19, and the agent runs in it (Claude Code in Apple Terminal), so the agent's dry-runs have it too.

## Finished phases (one line each)

- 0–7: package, safety core, `disk`, `uninstall` for apps and Homebrew, `junk`, main menu, first install.
- 8: two full code reviews (22 findings, fixed except the ones Damba left), rename to `taydic`, installed 0.2.0, first real uninstalls (AppCleaner, DuckDuckGo).
- 9: `taydic leftovers <name>` + menu option 4, installed as 0.3.0.
- 10: Roblox-test fixes (`~/Library` and temp/cache folders as strict locations, bundle ID prefix, privacy reset), orphans in the cache folder; installed as 1.0.0 and 1.1.0.
- 11: test lab (2026-12-12 to 12-16): `scripts/snap.sh` (read-only snapshots, reviewed by an independent agent) and `scripts/report.sh`; CotEditor, Vivaldi, Obsidian and Chrome measured. Fixes: recent-documents lists, dotfiles outside `~/Library`, a cask's download. Obsidian then scored 8 of 8. Chrome's updater → phase 12. Installed as 1.3.0. Details: `docs/history.md`.
- 12: helpers inside the app (2026-12-16): `Helpers.swift` (Chrome's GoogleUpdater and the like, same maker only, unticked, own block), a fix of the other-app rule (Claude Code URL Handler vs Claude.app); his real Chrome uninstall left only what's left on purpose. Installed as 2.0.0. Details: `docs/history.md`.
- 13: bottles of formulae (2026-12-18): `BrewDownload.formula` (bottle + manifest per version, rebuilt ones too), in the brew flow and `leftovers`; before it the `launchctl bootout` logging; his real `leftovers fastfetch` (by the agent, his exception). Installed as 2.1.0. Details: `docs/history.md`.
- 14: what brew autoremoves (2026-12-18): named before the brew question (`brew uninstall --dry-run`), afterwards their exact dotfiles and bottles offered (`brew list` before/after + Cellar check); `sqlite`/`cups` as macOS's own tools. Installed as 2.2.0. Details: `docs/history.md`.
- 15: an app's folder in its maker's folder (2026-12-18): `Leftovers.inMakersFolder` (`Google/Chrome` for `com.google.Chrome`, exact names, ticked, only `uninstall` and the brew flow; the helpers use it too). Installed as 2.3.0. Details: `docs/history.md`.
- 16: TidyCore ready for the GUI (2026-12-20): library product, `Remover.execute` (only paths in the plan, no sudo, nothing while a ticked app runs), device + inode checked before every move (the command too), a program never removes itself. Installed as 2.4.0. Details: `docs/history.md`.
- 17: the uninstall list in TidyCore (2026-12-20): `UninstallList` (list + plan) and `ReviewList.group`, for the command and the GUI; the command's output unchanged. Not installed (still 2.4.0). Details: `docs/history.md`.
- 18: what Kruimel needs from TidyCore (2026-12-20): `unknown` apps when brew fails or answers incompletely, every app of a cask is the cask's (`CaskApps.swift`), `package` access for what only the command may use, `JunkList`. Installed as 2.5.0. Details: `docs/history.md`.
