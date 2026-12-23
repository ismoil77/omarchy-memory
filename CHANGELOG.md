# Changelog

## 2.4.2

- 5 / 10 / 15 switch at once: the list always holds 15 apps and shows as many as you picked, so nothing waits for the next look.
- Hovering an app or one of its lines no longer moves anything: the size and the Stop button share one slot as wide and tall as the bigger of the two, so the name beside keeps its width.
- Kit 2.9.1: hovering a button no longer makes it look pressed for a moment.

## 2.4.1

- The header is straight: the name, the switch and the status share one middle, and every number in the switch has the same room around it.
- Kit 2.9.0: the square and the icon in the header are the same size in all my widgets.

## 2.4.0

- "You can close": what has been quiet for an hour and still holds memory, an app, a browser's quiet tabs or a development server left behind (its starter is gone, nobody is connected to its port), with one button and a confirmation. Tabs are unloaded, not closed. "Don't suggest" hides an app for good. Nothing is ever closed by itself. Terminals, agent sessions and what runs in a terminal are never suggested.
- Kit 2.8.3: button labels are no longer cut. The swap tile fits one line.
- When swap is what runs out, the app list is sorted by swap: the app that sits there is on top even if it holds little RAM. The caption says so.
- "Jumps in 12 hours": which apps grew suddenly (by 700 MB or more within about 15 minutes, at least doubling), when, and from what to what. One short look every 5 minutes, kept only until logout. `watch: false` turns it off.
- A shorter popup: zram moved into the card of what RAM is made of, the cache is no longer shown twice, jumps stand above the apps.
- Colours are qualified (`Commons.Color`), as Omarchy asks for Qt 6.12.
- The warning names the heaviest apps, so you know what to close.

## 2.3.9

- Kit 2.8.2: the big figure no longer touches the switch beside the name.

## 2.3.8

- The header's big figure follows the switch beside the name: available (19,3 ГБ), used (11,7 ГБ) or the percentage; the words beside it say what the figure is of.

## 2.3.7

- Kit 2.8.1: the switch beside the name keeps its top edge.

## 2.3.6

- The bar switch sits on the header's first line, right after ПАМЯТЬ: no row of its own (kit 2.8.0 Header.nameSide).

## 2.3.5

- The bar switch moves to the top, right under the header and before the chart. The header stays two lines.

## 2.3.4

- Percent is back in the bar switch: available / used / %. The icon stays on right click and `m`.

## 2.3.3

- The switch for what the bar shows has two choices, available and used, and no card of its own:
  a quiet caption "НА ПАНЕЛИ" and a small switch. Percent and the icon stay on right click and `m`.

## 2.3.2

- kit 2.7.3: the header no longer has a binding loop on the big figure's width.

## 2.3.1

- The switch for what the bar shows left the header: it was too wide and pushed "available" to a
  third line. It is now a small row "НА ПАНЕЛИ" above the buttons at the bottom. The header is two
  lines again. Right click on the bar and the `m` key still cycle.
- kit 2.7.2 (the header keeps its words beside the figure, two lines at most).

## 2.3.0

- What the bar shows is picked with a small switch in the header, at the top: each segment is the
  bar's label in that mode ("8.9G", "22.1G", "71%", the icon). The big button at the bottom is gone.
  Right click on the bar and the `m` key still cycle.
- The popup anchor is the kit's `PopupAnchor` (the same freeze, shared by the family).
- kit 2.6.0.

## 2.2.3

- The popup also holds its place while it fades out on close (it went back to the live button at
  once, and a label that had changed width in the meantime moved it in its last frames).

## 2.2.2

- The popup no longer moves while it is open. Omarchy's KeyboardPanel centres the card on its
  anchor's live position and width (`anchorScreenPos.x + anchorW / 2`, no animation); the bar label
  ("9.6G" → "69%") and the neighbours on the bar change both. The popup is now anchored to an item
  that holds the button's place from the moment it opened until it closes. The bar stays exactly as
  wide as its text.
- kit 2.4.0; the popup width is `Look.popupWidthWide`.

## 2.2.1

- Omarchy 4.6+ adds the label's width to the bar slot itself: `slotSize` is the icon slot again (the
  label was counted twice, leaving a gap). The bar is exactly as wide as its text.
- App icons: no tile behind them any more, just larger (2.6× the text size).

## 2.2.0

- The bar colour no longer blinks when a reading sits on a line: a level is left only once pressure
  is 3 points, swap 3% or free memory 2% back from the line that raised it (`Model.verdict` takes the
  last verdict). Going up is never held back.
- App sizes are PSS (`/proc/PID/smaps_rollup`) where the process can be read, in the list and inside
  an opened app: memory that Chrome's or Electron's processes share is counted once, not once per
  process. Another user's process keeps VmRSS. Read only while the popup is open.
- The header puts "used … of …" beside the percentage and always shows **available**, the number
  the bar shows by default. The bar mode is called "Available" (setting value stays `free`), so it
  is no longer confused with "free" in the legend, which is MemFree.
- The popup is wider (410 → 560), so the legend under the memory bar fits on one line.
- Apps: icons a little larger, every one in the same rounded tile (`AppIcon.framed`); each row is
  one line (the inner name, "growing" and swap follow the title, dimmer), so every row has one height
  and nothing moves when "growing" comes and goes.
- Swap traffic sits on the SWAP caption's line, right-aligned, in figures of one width: it no longer
  jumps or makes the tile grow.
- Nothing jumps any more: the bar slot is as wide as the widest label (so the popup, anchored to it,
  stays put when the number or the label mode changes), and the four tiles keep two detail lines
  (the cache tile changed height while freeing).
- The popup's content fades out at the top and bottom edges while scrolled, instead of being cut.
- kit 2.1.2: `Header.sayBeside`, `AppIcon.framed`, `Tile.aside`, `Tile.detailLines`, `ScrollFade`.

## 2.1.5

- Each process is read through one open `/proc/PID` directory: its name, memory and start time in
  the list (`apps.py`, `breakdown.sh`), and in `kill_group.py` the check and the signal itself. A
  PID reused in the middle of a scan can no longer lend its start time to the row of the process
  that had the number before.

## 2.1.4

- Stop and Force act on the processes captured at the first click, never on a name. Every row
  carries its processes as PID and start time; pressing × stores that list, and a refresh of the
  popup between × and Stop no longer changes what is stopped (the button counts the stored list).
- Force sends SIGKILL only to the processes that Stop signalled: a program that was restarted in
  the meantime under the same name is left alone. `kill_group.py` has no lookup by name any more.

## 2.1.3

- Stop on an inner line of the expanded list is bound to the processes the line was drawn from: each
  is named by its PID and start time, and a process is signalled only while it still has both. A PID
  reused before the handle is opened, even by a program of the same name, is left alone.

## 2.1.2

- Stop and Force signal through a pidfd (`kill_group.py` replaces `kill-group.sh`): each process is
  held first, its name is checked, and the signal goes to that very process. A PID that the kernel
  reused between the lookup and the signal can no longer be hit. Needs Linux 5.3 and Python 3.9;
  without them nothing is signalled.

## 2.1.1

- A landscape banner as the marketplace preview (the card crops a strip from the centre, a tall popup
  screenshot showed only its blurred top); a shorter description that says what the widget is first;
  the README shows the popup in both languages.

## 2.1.0 — family look and audit

- The family look (kit 2): one header, sections, buttons and signature across ismoil widgets.
- The popup is built the first time it opens, not at shell start on every monitor; the list of
  installed apps (names, icons) is built with it and each row is matched once, not at every reading.
- One warning for the whole desktop (two monitors used to send two), at most every 10 minutes; extra
  readings (opening, a key, IPC) no longer count toward it or add points to the 10-minute chart.
- Stopping an inner line goes through `kill-group.sh`, which looks the app's processes up again:
  a PID reused since the list was read is never signalled.
- An opened app that exits closes its row (the list was frozen and `breakdown.sh` kept running).
- `+` / `-` walk the presets from any count (12 → 15 / 10). `breakdown.sh` prints with `printf`.
- Removed unused texts and helpers.

## 2.0.0 — calm or danger, the way oomd sees it

- New look (kit 1.2): verdict chip, a 10-minute chart, what RAM is made of, tiles for pressure,
  swap, zram and cache, apps in a card with their icons.
- The verdict follows systemd-oomd: pressure and swap against its kill lines from `oomctl`, not
  "% used". `cautionPercent` / `warnPercent` are gone.
- zram ratio, swap traffic per second, memory each app keeps in swap, "↑ growing".
- **Free it now**: drops cached files through your app.slice's `memory.reclaim` (`swappiness=0`, no root).
- Open an app to see what is inside it (tabs, extensions, scripts per project) and stop one line.
- Rows keep their places under the pointer.
- A notification when memory nears oomd's line (`notify`).
- English and Russian (`language`), `textSize`, `animations`.
- Lighter: no process while the popup is closed (kernel files re-read in place); `apps.py` replaces
  a five-process `ps` pipeline and runs every 3 s instead of 1.5 s, only while open.

## 1.3.1 — safer Stop

- `kill-group.sh`: an empty name or a signal other than TERM/KILL signals nothing and exits 2; the
  name is matched literally (no backslash or regex expansion).
- The row says "Unable to stop" when the script gives no answer or "Stopping…" lasts over 5 s, and
  "Not running" when nothing by that name was left, instead of silently clearing.
- The script path is URL-decoded, so a plugins folder with spaces works.
- Manifest: `topProcesses` accepts 1–20. README: licence heading.

## 1.3.0 — theme colours

- Colours follow the theme: accent while memory is fine, yellow from `cautionPercent` (default 75),
  red from `warnPercent` (default 90). The bar label changes colour at the same levels.
- The popup uses the theme's popup text and background, with colours held to WCAG contrast.
- Usage thresholds live in `Model.level()`; tests for the library, `Contrast.js` and `kill-group.sh`.

## 1.2.0

- Stop a program from the process list (SIGTERM, then Force), with the kernel's refusals reported.
