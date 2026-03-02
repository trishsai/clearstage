# Design

Clearstage is used in the nervous minute before a call. It should feel calm, say exactly what will happen, and then get out of the way.

## Principles

1. **Say it before doing it.** Every change is listed before Prepare, in plain words.
2. **Separate known from unknown.** Confirmed, failed and "can't see" look different and are never merged into one green tick.
3. **One thing leads.** Prepare and Restore are the only strong buttons, and never appear together.
4. **Quiet on stage.** While you present, there is one small control and nothing else.

## Mark

<img src="../site/assets/icon.webp" alt="Clearstage app icon" width="96">

An open frame and a window that settles into it. In the menu bar the window is an outline when idle, and solid when a scene is live. It is drawn in code (`Theme.swift`, `make-icon.swift`) on a 24-unit grid.

Leave clear space of a quarter of its width. Don't close the frame, add a gradient to the mark, or recolour the window outside the green family.

## Colour

Neutrals do the work. Green means ready or live, ochre means attention, and nothing else is coloured.

| Role | Light | Dark | Used for |
| --- | --- | --- | --- |
| `paper` | `#FAF8F4` | `#181B1F` | Window background |
| `raised` | `#FFFFFF` | `#22262B` | Selected and lifted surfaces |
| `mist` | `#DFE6EB` | `#2A3038` | Quiet fills |
| `ink` | `#1B2127` | `#F1EFEA` | Text |
| `ink2` | `#56616C` | `#A9B3BD` | Secondary text |
| `ready` | `#2F6B57` | `#69AE95` | Ready, live, the primary button |
| `attention` | `#94570C` | `#E0A458` | Needs a look |

The live control floats over anything, so it keeps one look in both modes: `#1B2127` with `#F4F2EC` text.

Backdrops: **mist** (`#D3DCE3` to `#BAC7D1`), **paper** (`#F3F0E9` to `#E4DFD4`) and **ink** (`#272E36` to `#191E23`).

The app's source of truth is `app/Sources/Clearstage/Theme.swift`. The website keeps its own copy at the top of `site/styles.css`, with slightly different `mist` and `ink-2` values.

## Type

- **App:** the system font. 27 semibold for the headline, 14 medium for rows, 13 semibold for section titles, 12 for detail.
- **Website and images:** Instrument Sans. Headings are semibold at 88% width with tight tracking. Body text is 17 px at normal width.

## Shape and motion

- Corners: 13 on the app's main button, 8 on quiet buttons, 14 on website buttons.
- Windows settle and do not bounce: a critically damped spring, 0.42 s response.
- Small changes take 0.2 s, ease out. Presses scale to 0.98.
- With Reduce Motion on, movement becomes a 0.15 s fade. The website's demonstration opens on its finished state instead of playing.

## Words

- Short, plain sentences, British spelling, sentence case.
- Buttons name the action: Prepare, Pause, Restore, Hide, Keep.
- Say what happened and what to do next: "Go to it, then try again."
- Never say "safe", "invisible" or "private" about something a meeting app controls.
- Use "local preview", never "what they see".

## Images

Screenshots show the real app with made-up content from the stand-in apps. Never use a real person's desktop. Say so near the image when other apps are stand-ins.
