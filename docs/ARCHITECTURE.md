# Architecture

`ClearstageKit` does everything that inspects, changes or restores the workspace, and has no UI. `Clearstage` is the SwiftUI and AppKit app on top of it. The engine reaches macOS through one protocol, `WorkspaceSystem`, so tests can replace it with a fake.

Frames are in global points with the origin at the top left, as the window server and Accessibility report them.

## Preflight

![The preflight window: a local preview on the left and the planned changes on the right](images/preflight.png)

`Preflight.report` turns a scene, the chosen windows and a snapshot into a list of planned actions and findings. Each finding is a confirmed issue, confirmed fine, or something Clearstage cannot inspect. Only actions marked ready are run, minus any the user skipped.

## Write-ahead journal

`StageSession` holds the scene, a snapshot taken before anything changed (windows front to back, apps, displays, front app) and a list of entries, one per change.

1. The session is written before the first change. If that write fails, Prepare does nothing.
2. Each entry is written as `intended` before its change is attempted. If that write fails, the change is not made.
3. After reading the result back from macOS, the entry becomes `applied` or `failed`. Restore later marks it `restored`, `notNeeded` (with a reason) or `failed`.

The whole session is rewritten atomically to `session.json` each time. When a restore completes it is renamed to `last-session.json`.

Engine operations run one at a time. A Restore requested during Prepare stops further changes and then runs.

## Prepare

Bring the chosen windows forward, hide other apps, minimise sibling windows, arrange, cover the desktop, keep the display awake, run the Focus shortcut. The chosen window is brought forward again at the end. Every request is verified by reading the state back; macOS return values are not trusted. A window that settles at a different size is recorded where it landed.

Hiding skips Clearstage, the chosen apps, apps the scene keeps and the meeting apps (Zoom, both Teams identifiers, Webex). Only regular apps (those with a Dock presence) are considered.

Sibling windows whose title looks like a Meet, Teams or Zoom call are not minimised.

Switching window while live records its changes in the same journal. So does hiding an app that turned up mid-scene: `Arrivals` compares the apps now showing on the stage display with those showing when things last settled, and the live control offers Hide or Keep.

## Restore

Entries that are `intended`, `applied` or `failed` are processed newest first.

- **Hidden or shown apps:** all entries for one app are settled together, back to its state before Prepare.
- **Moved windows:** all moves of one window are settled together, back to the earliest position. A window Clearstage moved goes back even if you have moved it since. Two attempts, checked within 2 points.
- **Minimised windows:** unminimised.
- **Backdrop and display assertion:** removed.
- **Focus:** the off shortcut runs, unless the on shortcut is known not to have run.
- **Stacking order and front app:** restored last, in up to two passes.

An app that has quit or a window that has closed is `notNeeded`. Anything `failed` keeps the session open so Restore can be tried again. Stacking order that does not match does not by itself make the restore incomplete, but the message after Restore says so.

A single change can also be put back on its own from the list shown when paused.

## Recovery and the guardian

At Prepare, Clearstage starts a small second copy of itself, the guardian. It waits for the app's process to exit. If a session owned by that process is still on disk, it reopens the app, at most once per session.

At launch, a stored session is "interrupted" if the Mac has restarted since, or its owner process is gone (a reused process ID is detected by start time). The app then shows the interrupted screen with "Restore my workspace" and "Leave things as they are". The second keeps the workspace as it is and files the record as `last-session.json`.

During recovery the backdrop and display assertion need nothing, because they ended with the old process. After a restart, apps are found again by bundle identifier and windows by title, so a window without a title, or with a changed title, may not be found. The guardian does not survive a restart; open Clearstage yourself.

## Backdrop, not Finder settings

To clear the desktop, Clearstage puts its own window on every display, one level above the desktop icons and below normal windows. It ignores the mouse and joins all Spaces. No Finder setting, file or wallpaper is changed, so if Clearstage stops, the window goes with it and nothing needs undoing.

"Cover this display", used while paused, is a separate window above normal windows on the stage display.

## Spaces

Snapshots list on-screen windows of the current Space only. Accessibility also reaches only windows on the Space in front, plus minimised ones.

So a moved or minimised window may be unreachable at Restore, for example when you are in a full-screen app. Clearstage then activates the window's app, which takes macOS to that Space, and waits up to 1.5 seconds. If the window is still out of reach, the entry fails with "Go to it, then try again" and the record is kept. Clearstage has no API for switching Spaces and uses no private ones.

## Known limits

- Windows on other Spaces are not listed or arranged. Full-screen windows are not moved.
- Menu bar apps and other apps without a Dock presence are not hidden. The menu bar, Dock and notification banners are not covered.
- Some apps have a minimum or fixed window size and will not take the planned frame.
- Stacking order is best effort; without Accessibility it is restored app by app.
- Apps quit or windows closed during a session stay that way.
- Pressing Prepare after an incomplete restore tries that restore once more, then replaces the old record.
- An app that opens mid-scene is noticed by a check once a second, so it can be visible for a moment. Clearstage never hides it unasked.
- Quitting restores first only while live, not during the moments of preparing or restoring; the next launch offers recovery.
- The guardian reopens the app once per session only.
- A second display, a restart mid-scene and several other cases are untested. See [verification](VERIFICATION.md).

## Environment variables

For tests and development: `CLEARSTAGE_DATA_DIR` moves the data folder, and `CLEARSTAGE_ONLY_BUNDLE_PREFIX` limits every action to apps whose bundle identifier starts with it.
