<p align="center">
  <img src="docs/images/cover.png" alt="Clearstage: share your screen, not your whole desktop. The app shows a preview of the tidy desktop beside a list of every change it will make." width="100%">
</p>

<p align="center">
  <a href="https://github.com/trishsai/clearstage/releases"><img src="https://img.shields.io/github/v/release/trishsai/clearstage?include_prereleases&label=release&color=2F6B57" alt="Latest release"></a>
  <a href="https://github.com/trishsai/clearstage/actions/workflows/checks.yml"><img src="https://github.com/trishsai/clearstage/actions/workflows/checks.yml/badge.svg" alt="Checks"></a>
  <img src="https://img.shields.io/badge/macOS-14%20or%20later-1B2127" alt="macOS 14 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-53606B" alt="MIT licence"></a>
</p>

<p align="center">
  <a href="https://clearstage-mac.vercel.app">Website</a> ·
  <a href="#install">Install</a> ·
  <a href="#use-it">Use it</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="docs/PRIVACY_AND_PERMISSIONS.md">Privacy</a> ·
  <a href="docs/VERIFICATION.md">What was tested</a> ·
  <a href="CONTRIBUTING.md">Contribute</a>
</p>

# Clearstage

You are about to share your screen, and your inbox, a private chat and forty desktop files are on it. Hiding them takes a minute. Putting them back afterwards takes longer.

Clearstage is a Mac app that does both. It shows you the plan, sets the window you want to present on a clean desktop, and puts your workspace back when you finish.

> [!IMPORTANT]
> **Status: Alpha 1.** The app works, and has been tested on one Mac with stand-in apps. It has **not** been tested in a live Zoom, Google Meet or Teams call. It is not notarised by Apple, so the first launch takes an extra step.

## What it does

| | |
| --- | --- |
| **Shows the plan first** | A scale preview of your display and a list of every change, before anything moves. Skip any step you don't want. |
| **Clears the stage** | Hides other apps, covers the desktop, minimises sibling windows, moves your window into place and keeps the Mac awake. |
| **Remembers how you present** | Scenes save the layout, backdrop, notes and timer. Four are built in: Quick Share, Product demo, Class and Recording. |
| **Stays in your control** | A small control switches windows, pauses, and tells you if another app turns up on stage. |
| **Puts it all back** | Every change is written to disk before it is made. Restore checks each one and says what it could not undo. |
| **Survives a crash** | If Clearstage is killed mid-scene, a small helper reopens it and offers to finish the restore. |

It has no account, no analytics and no network code.

## See it

**1. Before you share.** Everything is showing.

<img src="docs/images/before.png" alt="A cluttered Mac desktop: notes, an inbox, a household budget and a private chat around a project roadmap" width="100%">

**2. Live.** Only the roadmap is on stage. "Switch window" brings up another one.

<img src="docs/images/switch-window.png" alt="The roadmap centred on a plain backdrop, with Clearstage's dark control open on a list of windows to switch to" width="100%">

**3. If another app opens while you present,** the control tells you and offers to hide it.

<p align="center"><img src="docs/images/new-app-notice.png" alt="The Clearstage control saying Banter is showing too, with Keep and Hide buttons" width="504"></p>

Press Restore and the first picture comes back. [Watch the 29-second recording](https://clearstage-mac.vercel.app/#how).

<sub>These are the real app on macOS 15.6. The other apps, their contents and the desktop files are stand-ins made for the demo. The Dock and menu bar icons were left out of the recording.</sub>

## Install

Needs macOS 14 or later, on Apple silicon or Intel.

1. Download **Clearstage-0.1.0-alpha.1.zip** from the [Alpha 1 release](https://github.com/trishsai/clearstage/releases/tag/v0.1.0-alpha.1).
2. Unzip it and move Clearstage to Applications.
3. Open it once. macOS will block it, because this build is not notarised. Dismiss the warning.
4. Open System Settings, go to Privacy & Security and choose **Open Anyway**. The button is there for [about an hour](https://support.apple.com/guide/mac-help/mh40616/mac) after the blocked attempt.

Apple advises against opening apps it has not checked, and that is a fair default. If you would rather not rely on this download, [build it yourself](#build-from-source), or confirm that GitHub built the file from this source:

```sh
gh attestation verify Clearstage-0.1.0-alpha.1.zip --repo trishsai/clearstage
```

## Use it

1. Open the window you want to present, then open Clearstage and choose that window.
2. Read "When you press Prepare", and switch off anything you want left alone.
3. Press **Prepare**, or ⌃⌥⌘P.
4. Start sharing in your meeting app, and check its own preview of what it sends.
5. When you finish, press **Restore**, or ⌃⌥⌘R.

**Permissions are optional.** Without any, Clearstage can hide apps, cover the desktop and restore both.

| Permission | What it adds |
| --- | --- |
| Accessibility | Moving, resizing and minimising windows, and putting them back |
| Screen Recording | Window titles and the local preview. Pictures stay in memory and are never saved |

**In a call.** Zoom, Teams and Webex apps are never hidden. Google Meet runs in a browser, so if that browser is not the one you are presenting, choose Keep for it. If the call and your presentation share a browser, give the call its own window.

### Scenes

| Scene | Layout | Backdrop | Notes | Planned length |
| --- | --- | --- | --- | --- |
| Quick Share | Centred | Mist | Off | None |
| Product demo | Fill | Mist | On | 20 minutes |
| Class | Fill | Paper | On | 50 minutes |
| Recording | 16:9 | Ink | Off | None |

Edit these or make your own. A scene can also run two shortcuts you make in Apple's Shortcuts app, one to turn a Focus on and one to turn it off.

## How it works

```mermaid
flowchart LR
  A[Preflight<br>read the workspace,<br>build a plan] --> B[Write the intention<br>to disk]
  B --> C[Make the change]
  C --> D[Read it back<br>from macOS]
  D -->|next change| B
  D --> E[Live]
  E --> F[Restore<br>newest first,<br>check each one]
  E -. Clearstage is killed .-> G[Helper reopens it]
  G --> F
```

The app is Swift, SwiftUI and AppKit, with no third-party packages. `ClearstageKit` holds everything that touches your workspace and has no interface. It reaches macOS through one protocol, so the tests can swap in a fake Mac.

It uses public APIs only. macOS gives apps no reliable way to do some things people ask for, and Clearstage says so instead of pretending. [Architecture](docs/ARCHITECTURE.md) covers the journal, recovery and Spaces. [Research](docs/RESEARCH.md) lists the Apple documentation behind those choices.

## What works, and what is untested

| | State |
| --- | --- |
| Prepare, switch, pause and Restore | Working. Checked on one Mac, macOS 15.6, with stand-in apps |
| Recovery after a forced quit | Working. Tested by killing the app mid-scene |
| Planning, journal and restore logic | Covered by automated tests on macOS 15 (Apple silicon and Intel) and macOS 26 |
| Launching on Intel and on macOS 26 | Checked on GitHub's machines. Nobody has presented with it there |
| A live Zoom, Meet or Teams call | **Not tested** |
| A second display | **Not tested** |
| Restarting the Mac mid-scene | **Not tested** |
| macOS 14, or macOS 27 and later | **Not tested** |

Clearstage never claims to know:

- what your meeting app is sending. Its preview shows your own Mac.
- that notifications are silenced, or that a Focus is on.
- that speaker notes are invisible to screen capture. Apple says apps can no longer rely on that, so share one window or keep notes on another display.

It also cannot manage windows on other Spaces, move full-screen windows, hide the menu bar or Dock, or reopen something you closed. [Verification](docs/VERIFICATION.md) has the evidence and a script for testing a real call. If you run it, please [send the result](https://github.com/trishsai/clearstage/issues/new?template=meeting-test.yml).

## Build from source

Needs Xcode 16 or later.

```sh
git clone https://github.com/trishsai/clearstage.git
cd clearstage
app/scripts/build-app.sh release
```

This writes a universal app to `~/Library/Caches/clearstage-out/release/` and a zip to `dist/`. Building happens in Caches because signing needs extended attributes, which exFAT drives lack.

### Test

```sh
cd app && swift test                             # unit tests; touches no windows
app/scripts/smoke-test.sh dist/Clearstage-*.zip  # from the repository root: checks and launches a build
```

Two more tests launch throwaway apps and hide them. They are off unless you set `CLEARSTAGE_LIVE_TESTS=1`.

### Configure

There are no keys or accounts, so there is no `.env` file. These variables are optional and for development:

| Variable | Used by | Effect |
| --- | --- | --- |
| `SIGN_IDENTITY` | `build-app.sh` | Signs with your Developer ID instead of ad hoc. It does not notarise |
| `CLEARSTAGE_DATA_DIR` | the app | Keeps scenes and the restore record in another folder |
| `CLEARSTAGE_ONLY_BUNDLE_PREFIX` | the app | Limits every action to apps whose identifier starts with this |
| `CLEARSTAGE_LIVE_TESTS` | `swift test` | Also runs the two live tests |

### Website

The site is plain HTML, CSS and JavaScript with no build step.

```sh
python3 -m http.server 8000 --directory site
```

## Project layout

```
app/
  Sources/ClearstageKit/    inspects, changes and restores the workspace
  Sources/Clearstage/       the app: windows, live control, backdrop
  Sources/Fixture/          stand-in apps for tests and the demo, never shipped
  Tests/                    unit and live tests
  scripts/                  build, smoke test, link check, icons
docs/                       architecture, privacy, design, research, test evidence
site/                       the website
```

## Contribute

The most useful thing right now is a test in a real call. [CONTRIBUTING.md](CONTRIBUTING.md) explains how, and how to change the code safely. [DESIGN.md](docs/DESIGN.md) covers the look and the wording. Please report security problems [privately](SECURITY.md).

## Licence

[MIT](LICENSE) © 2026 Trishanth Ghattamaneni. The website and cover image use [Instrument Sans](site/fonts/OFL.txt) under the SIL Open Font License 1.1.

Zoom, Google Meet, Microsoft Teams and Webex belong to their owners. Clearstage is not affiliated with them.
