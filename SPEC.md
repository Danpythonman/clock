# Clock — Spec

A minimal static web clock: digital, analog, or both, with an optional countdown timer and titles.
No runtime dependencies; Vite only builds. This file lists what the app must do.

## 1. Display

- **Display mode:** Digital, Analog, or Both. `M` cycles through them.
- **Theme:** Dark, Light, Amber, Ice. The default follows the OS light/dark preference.
- **Font** (digital readouts only): Sans, Mono, Serif, 7-Seg (bundled DSEG7 Classic). In 7-Seg,
  AM/PM, the date and the timer label use a regular face.
- **Options:** 24h, Seconds, Date toggles.
- Each digital readout scales to fill its box without overflowing. It re-fits on resize, when a
  font loads, and when its character count changes.
- Layout adapts to portrait vs. landscape and to what is showing (clock, timer, or both).

## 2. Titles

- **Page title:** optional, above everything, up to 100 chars, wraps to at most two lines. When set,
  the panels shrink to make room.
- **Clock title:** optional, above the clock panel, up to 60 chars, one line with an ellipsis.
- **Timer title:** optional, above the timer panel, up to 60 chars, one line with an ellipsis. It
  belongs to the current timer and goes away when the timer is cleared.
- Set from the **Titles** modal (Title button). The Timer title field only shows while a timer is
  set. Blank means no title. Values are trimmed.
- **Descenders are never clipped.** Letters like g, j, p, q, y show in full in the page title
  (both lines, when wrapped), the clock title and the timer title, in every theme and at every size.
  The two-line limit on the page title and the one-line ellipsis on the panel titles stay.

## 3. Timer (countdown)

- Set from the **Timer** modal (Timer button or `T`): optional title, duration (with presets 5m,
  10m, 15m, 25m, 30m, 1h), and when it starts:
  - **Now**, optionally with "Already passed" time counted as elapsed (must be less than the
    duration).
  - **At** a clock time. The nearest occurrence (yesterday, today or tomorrow) is used. A past time
    counts as already elapsed (rejected if the timer would already be over). A future time waits
    and shows "Starts 8:30 AM", then starts on its own.
- Start times align to whole seconds so the countdown ticks in step with the clock.
- **Pause/Resume:** `Space`, or the button in the modal. Not available before the timer starts or
  after it ends.
- **Clear** removes the timer.
- **Show:** while a timer is set, choose Clock, Timer, or Both. Setting a timer while Show is Clock
  switches it to Both.
- The digital readout shows the time remaining plus a label: "Ends …", "Starts …", "Paused" or
  "Done". The analog face fills like a pie as time passes.
- When it finishes: three beeps (if audio was unlocked by a user gesture) and the readout blinks in
  the accent colour. Reloading a finished timer does not chime again.

### 3.1 Duration input

Both **Duration** and **Already passed** use the same parser. Input is case-insensitive and extra
whitespace is ignored. The result is rounded to whole seconds. Empty means 0 (so Duration then shows
its error, and Already passed means none).

Accepted forms:

| Form | Examples | Meaning |
|---|---|---|
| Bare number = minutes | `25`, `2.5` | 25 min, 2 min 30 s |
| Colon | `1:30`, `1:02:03` | m:ss, h:mm:ss |
| Number + unit, spaced or not | `25m`, `25 min`, `25minutes`, `90 sec`, `1.5 hours` | |
| Several parts | `1h30m`, `1h 30m`, `1 hour 30 minutes`, `2m 10s` | sum of parts |
| Connectors between parts | `1 hour and 30 minutes`, `1h, 15m`, `1 hr, 5 min and 3 sec` | sum of parts |
| Trailing bare number = next smaller unit | `1h30`, `2m30`, `1 hour 15` | 1h30m, 2m30s, 1h15m |
| `a` / `an` / bare unit = 1 | `an hour`, `a minute`, `hour` | 1 h, 1 min, 1 h |
| Half / quarter | `half an hour`, `half a minute`, `a quarter of an hour`, `quarter hour` | 30 min, 30 s, 15 min |
| "and a half" | `an hour and a half`, `1 hour and a half`, `2 and a half hours`, `1 and a half minutes` | 1h30m, 1h30m, 2h30m, 1m30s |

Unit spellings:

- **Hours:** `h`, `hr`, `hrs`, `hour`, `hours`
- **Minutes:** `m`, `min`, `mins`, `minute`, `minutes`
- **Seconds:** `s`, `sec`, `secs`, `second`, `seconds`

Rules:

- Each unit may appear at most once, and parts go from larger to smaller units (`30m 1h` is
  rejected).
- Numbers are non-negative and may have decimals (`1.5h`). Fractions like `1/2` and `½` are not
  accepted.
- Anything else is rejected with the existing error messages, and the timer is not started.
- The hint under the fields reflects the new forms, e.g. "25, 1:30, 1h30m, 90 sec, an hour and a
  half."

## 4. Interaction

### 4.1 Controls bar

- A bottom bar with Display, Theme, Font, Options, Title, Timer, Show (only while a timer is set),
  Fullscreen, and the wake-lock status.
- The bar and the cursor hide after 3 s idle. They stay visible while a modal is open, while the bar
  is hovered, or while it has keyboard focus.

### 4.2 Click to edit

Clicking a part of the display opens the modal that edits it:

| Click on | Opens | Focused field |
|---|---|---|
| Page title | Titles modal | Page title |
| Clock panel (clock title, analog face, digital readout or date) | Titles modal | Clock title |
| Timer title | Timer modal | Title |
| Rest of the timer panel (face, readout, label) | Timer modal | Duration |

- Clicks on empty space do nothing.
- Hovering a clickable area shows a pointer cursor; nothing else changes visually. While the display
  is idle the cursor stays hidden, as it does now.
- **Single vs. double click:** double-clicking anywhere on the display still toggles fullscreen.
  A single click waits for the browser's double-click window (about 300 ms) before opening the
  modal. If a second click arrives in that window, it is a double-click: fullscreen toggles and no
  modal opens.
- Touch: tap = click, double-tap = double-click.
- Clicks do nothing while a modal is open (clicking the backdrop still closes it).
- After a modal closes, `Space` still pauses/resumes (focus is not left on a clickable element).

### 4.3 Keyboard

- `F` fullscreen, `M` cycle display mode, `T` open the Timer modal, `Space` pause/resume.
- Shortcuts are ignored while a modal is open or when Ctrl, Meta or Alt is held.

### 4.4 Modals

- `Esc`, Cancel, or a backdrop click closes without saving. Enter / the primary button saves.

## 5. Persistence

- Settings (mode, theme, font, show, page title, clock title, 24h, seconds, date) are stored in
  localStorage under `clock-settings`. The timer (title, duration, start, paused) is stored under
  `clock-timer`, so it survives a reload.
- If storage is unavailable, the app works with defaults and nothing persists.

## 6. Platform

- **Fullscreen:** button, `F` or double-click. The button is hidden where the Fullscreen API is
  missing (e.g. iPhone Safari).
- **Screen Wake Lock:** keeps the screen on while the page is visible. It is re-acquired on
  interaction and when the page becomes visible again. The status shows "Screen on" or "Screen may
  sleep". HTTPS (or localhost) is required.
- Static build with relative paths, deployable to any static host or subfolder (see `deploy.sh`,
  `setup-s3.sh`).

## 7. Out of scope

- Count-up stopwatch, multiple timers, custom chime sounds, and a clock-settings modal (clock
  options stay in the bottom bar).
