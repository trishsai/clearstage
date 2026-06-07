# Verification

Measured on 25 December 2026 on macOS 15.6.1, Apple silicon, one built-in display. Window tests used real windows of stand-in apps, not anyone's own apps.

## Results

| Claim | How tested | Result | Not tested |
| --- | --- | --- | --- |
| Planning, journal, restore and storage logic | 60 tests (`swift test`) | 58 pass, 2 opt-in live tests skipped by default. Both passed when run on their own earlier | Real apps other than the throwaway ones in the live tests |
| Works with no permissions | Prepare and Restore on stand-ins | Hid 4 apps, covered the desktop, kept the Mac awake, restored all | Users' own apps |
| Restore returns the workspace, with Accessibility | Prepare, switch to another app, Restore; before and after compared (files in `docs/evidence/`) | Prepare hid 4 apps, minimised a sibling window, moved and resized a window. Frames within 2 points, hidden state, stacking order and front app all matched | Third-party apps that refuse resizing |
| Speed | Timed during the same runs | Prepare 0.5 to 1.1 s, Restore 1.9 to 2.5 s. The stored run shows 0.45 s and 2.65 s | Many apps or slow apps |
| Recovery after a crash | `SIGKILL` while live | A helper reopened the app, which showed the interrupted screen. After "Restore my workspace" everything came back, once the bug below was fixed | Restart of the Mac mid-scene |
| Restore reaches a window on another Space | The same stuck session, after the fix; regression tests added | Restored completely | Other Space arrangements |
| Release build is universal, ad hoc signed, without lab code or network symbols | Inspection of the built app | Confirmed. Gatekeeper rejects it, so first launch needs Open Anyway | The Open Anyway steps themselves, Developer ID signing, notarisation |

### On GitHub's machines

[Every push](https://github.com/trishsai/clearstage/actions/workflows/checks.yml) builds the universal app, then runs these on macOS 15 (Apple silicon), macOS 15 (Intel) and macOS 26 (Apple silicon):

- the unit tests, which use a fake Mac and touch no windows
- `app/scripts/smoke-test.sh`, which checks the release's signature, architectures and version, looks for network code, and checks that the app opens and stays open for 8 seconds

This shows that Clearstage builds and starts there. It does not show that Prepare and Restore work there, because no windows are arranged.

### Bug found by the crash test

With a full-screen app in front, the moved window was on another Space, could not be reached and was reported as failed. Clearstage now activates that window's app to reach its Space first. The same stuck session was then restored completely.

### What the stored evidence shows

`docs/evidence/` holds one run with both permissions: the workspace before, the workspace after, and the verdict. Banter, one of the stand-ins, was opened in the middle of the scene to test the notice about new apps. It is therefore in the "after" file and not in "before", and `stackingMatches` reads false for that reason alone. The four windows that were there from the start came back in the same order. In the run before it, with no extra app, `stackingMatches` was true.

## Not tested

- Any live Zoom, Google Meet or Teams call or test meeting.
- A second display.
- A restart mid-scene.
- Presenting on Intel hardware or on macOS 26. It has only been launched there.
- Any use of macOS 14, or macOS 27 and later.
- Real Focus shortcuts.
- The ⌃⌥⌘ shortcuts pressed by hand.
- Third-party apps that refuse resizing.

## Screen Recording results

Run on the same Mac after Accessibility and Screen Recording were granted to the development build.

| Claim | Result |
| --- | --- |
| Window titles and local previews appear | Yes, in the app and in the recording |
| Prepare, switch, Restore with both permissions | Every recorded change restored, positions, hidden state and front app matched |
| An app that opens mid-scene is noticed | Yes. Banter was reported, hidden when asked, and shown again by Restore. Checked once a second, so it can be visible first |
| The whole flow by real clicks | The [recording](../site/assets/tour.mp4). The windows were identical before and after |
| A window that asks not to be captured | Left out of a ScreenCaptureKit capture of the whole display **on this Mac, macOS 15.6.1**. This says nothing about Zoom, Meet or Teams, and Apple says not to rely on it, so Clearstage does not promise it |

About the recording: the wallpaper, desktop files and five apps are stand-ins. Other apps, the Dock and menu bar icons were filtered out. It was trimmed at three points. Two removed a window from an unrelated app that opened during the take, which is what led to the notice about new apps. One removed the end receipt, which counted an app hidden twice as two apps. That count is fixed in the release.

## Meeting apps

"Local" means something Clearstage did on this Mac, shown only with stand-in apps. It says nothing about what a call receives.

| App | Local Clearstage result | Depends on the meeting app | Tested in a call |
| --- | --- | --- | --- |
| Zoom | Zoom's app is excluded from hiding. Other apps hide, the desktop is covered, the chosen window is placed | What the shared window or screen includes, its own notification setting, whether notes or the live control appear | No |
| Google Meet | Same arrangement. A call window in the presenting browser is left alone if its title looks like a call. A different browser holding the call is not protected: choose Keep for it | Tab, window or screen options in that browser, computer audio, whether notes or the live control appear | No |
| Teams | Teams' app is excluded from hiding. Same arrangement | What the shared window or screen includes, computer sound including notification sounds, administrator limits, whether notes or the live control appear | No |

## Manual call script

Needs a presenter, a second participant on another device, and a test meeting. Use made-up content only. Run it once for each app, and record the macOS version, meeting app version and results.

Setup

1. Presenter: open a document to present, two unrelated apps with visible windows, and a second window of the presenting app. Put a file on the desktop.
2. Start a test meeting and have the second participant join.
3. For Meet: either use a different browser for the call and keep it in the scene, or use one browser and skip the minimise step.
4. In the scene, turn on speaker notes and type a marker such as `NOTES-CHECK`.

Window share

5. Press Prepare. Presenter notes anything that failed.
6. Share only the presented window.
7. Participant: confirm only that window is visible, with no notes, live control or other apps.
8. Presenter: trigger a notification, for example from a reminder. Participant says whether it appeared or was heard.
9. Use "Switch window" to another app. Participant reports what they see; a window share may stay on the first window or go blank.

Whole-screen share

10. Stop sharing, then share the entire screen.
11. Participant: report each of these: chosen window, other apps, desktop files, menu bar, Dock, `NOTES-CHECK`, the live control, notification banners.
12. Turn on computer audio if the app offers it, trigger a notification, and ask what was heard.
13. Press Pause and turn on "Cover this display". Participant confirms they see only "Back in a moment". Resume.

Restore

14. Stop sharing, press ⌃⌥⌘R, and confirm the call is still connected and every app and window is back.

A pass for one app, version and share type is not a pass for the others.
