# Ideas

Ideas Damba liked but parked, mostly because they aren't KISS. Nothing here is built or planned. Pick one up only when he asks.

## A trash-can logo in the TUI (2026-12-20)

A small trash can above the main menu, because taydic moves almost everything to the Trash. Damba liked it but parked it: "not KISS any more". Not in the logo in `assets/` (that's `>_ tidy`).

If it's ever built: only in the main menu (`pickFromMenu` in `Sources/tidy/MenuCommand.swift`); the other screens need their lines for the list. Colour the lid orange with 256-colour code 202 (`\e[38;5;202m` … `\e[0m`), added after `fit`, like `reverseVideo`, because `fit` counts the colour code's characters too. The screens use no colour now, so the lid would be the only accent. Half blocks (`▄▀█`) can show thin seams between lines, depending on the font and line spacing.

**1. Moods.** The face follows the situation. The agent's pick: only "normal" and "dry-run" in the menu (the wink says nothing is removed for real; `[dry-run]` stays next to it). "Nothing found" doesn't belong in the menu.
```
  ▄▄▄██▄▄▄    ▄▄▄██▄▄▄    ▄▄▄██▄▄▄
   █•  •█      █•  ─█      █─  ─█
   █ ╰╯ █      █ ╰╯ █      █ ── █
   ▀▀▀▀▀▀      ▀▀▀▀▀▀      ▀▀▀▀▀▀
   normal      dry-run     nothing found
```

**2. Mini.** One line less, eyes only.
```
  ▄▄▄██▄▄▄
   █•  •█   taydic 2.5.1
   ▀▀▀▀▀▀
```

**3. Thin lines.** Lighter, like the `─` lines already in the screens.
```
     ╭──╮
   ──┴──┴──
    │•  •│
    │ ╰╯ │   taydic 2.5.1
    ╰────╯
```

**4. A bite.** Lid up, junk falling in.
```
  ▄▄▄██▄▄▄
     ▪ ▖
   █•  •█
   █ ╰╯ █   taydic 2.5.1
   ▀▀▀▀▀▀
```

**5. The existing logo as its face.** `>_` with the underscore orange, in line with the README and icon. The runner-up.
```
  ▄▄▄██▄▄▄
   █ >_ █   taydic 2.5.1
   ▀▀▀▀▀▀
```

**6. No face.** The plain, sober bin with ribs.
```
  ▄▄▄██▄▄▄
   █┃┃┃┃█
   █┃┃┃┃█   taydic 2.5.1
   ▀▀▀▀▀▀
```

Preview of 1 (normal and dry-run) in a terminal, with the lids orange; it only prints text:
```
printf '\n  \e[38;5;202m▄▄▄██▄▄▄    ▄▄▄██▄▄▄\e[0m\n   █•  •█      █•  ─█\n   █ ╰╯ █      █ ╰╯ █\n   ▀▀▀▀▀▀      ▀▀▀▀▀▀\n\n'
```
