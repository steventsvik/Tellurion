# Tellurion interface style guide

Rules for everything drawn around the terminal: the sidebar, tab strips, tool windows and
overlays. The values live in `Sources/Features/Tellurion Style/TellurionStyle.swift`; this
file says what each one is for.

The interface is quiet so the terminal and the agents' work stand out. Greys carry the
chrome. Gold means something: use it for state and for the one action that matters.

## Color

Use the roles on `Tellurion`, never a literal color.

| Role | Use |
|---|---|
| `ink` | The window's background, and text on gold. |
| `panel` | The sidebar and panels lifted off the background. |
| `raised` | Hover, the selected row, cards inside a panel. |
| `line`, `lineStrong` | Hairlines. `lineStrong` only around something selected or floating. |
| `text` | What a person reads. |
| `muted` | Secondary lines, labels, placeholders. |
| `dim` | Decoration and disabled marks. Too faint for text a person must read. |
| `gold` | Working, waiting on you, the selection's accent, the primary button. |
| `live` | Done, passed, running fine. |
| `warn`, `danger` | A problem to look at; something failed or will be lost. |
| `core` | The AI itself: sprites, the sigil. Not for controls. |

- One gold button per area: the action that moves the work forward. The buttons beside it are plain.
- Cancel, Close and Dismiss are never colored.
- State is never shown by color alone: pair it with a mark or a word.

## Type

The interface is set in the system font; JetBrains Mono (`Tellurion.mono`) is for what is
literal: code, commands, paths, branches, ports, diff counts and model names.

Text is one of the sizes in `Tellurion.TextSize`:

| Size | Points | Use |
|---|---|---|
| `micro` | 10 | Badges and counters only. |
| `caption` | 11 | Section labels, timestamps, meta. |
| `label` | 12 | Secondary lines, buttons, dense rows. |
| `body` | 13 | The default. |
| `heading` | 15 | A heading inside a window. |
| `title` | 17 | A window's title. |
| `large` | 21 | A page's headline figure or name. |
| `display` | 30 | One big number. |

- Pass a `TextSize`, not a number. A number is only for text that scales with something.
- Section labels are sentence case, `caption`, semibold, `muted`. No tracked capitals.
- Weight carries emphasis: semibold for names and headings, medium for the rest.

## Shape and depth

Corners are one of `Tellurion.Radius`: `small` (4) for chips and badges, `control` (6) for
buttons, fields, rows and tabs, `card` (10) for cards and panels, `sheet` (14) for floating
sheets. Pills and dots are fully round.

There are three levels of depth and no fourth:

1. A hairline. The default for nearly everything.
2. A hairline and a fill one step lighter: a card, the selected row.
3. A shadow: only for what floats above the window (menus, the jump box, sheets).

Don't put a bordered card inside a bordered card. Group with space and a label first.

## Layout

- Lists are rows, not cards. A row is one or two lines: what it is, then its state.
- Align to a grid: text left, numbers and times right, in mono so they line up.
- Three levels at most in a list, and each must look different: a project, a task, a session.
- High-frequency actions are visible; the rest go in a menu.

## Behaviour

- Feedback matches the wait: nothing under 100 ms, a disabled control up to a second, a
  spinner or a changed label after that, stages and progress past three seconds.
- A control never changes size while it works. Reserve the space first.
- Every dialog opens with focus where Return does the expected thing, and Esc backs out.
- A shortcut shown in the interface is one that works there.
- Words say what happened, not what was hoped for: no "done" before a result exists.

## Motion and cost

The chrome is in every window, so small costs multiply. Follow the performance rules in
`CLAUDE.md`: no endless SwiftUI animations or continuous timelines in the chrome, motion
gated on `tellurionMotion`, shadows with a path, hidden views doing no work. Motion shows
what changed (a row arriving, a pane splitting); it never decorates. Respect Reduce Motion.

## When this guide is silent

Find the nearest similar screen and match it. If two screens disagree, fix both.
