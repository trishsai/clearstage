# Privacy and permissions

Clearstage has no account, no analytics and no network code. Everything it saves stays in files on your Mac.

## Permissions

Both are optional. Clearstage explains each one before macOS asks.

| What | No permission | Accessibility | Screen Recording |
| --- | --- | --- | --- |
| Hide and unhide apps | Yes | | |
| Bring your window forward | Yes, but macOS picks which window of the app comes first | Raises the window you chose | |
| Cover the desktop | Yes | | |
| Keep the display awake | Yes | | |
| Timer, pause, speaker notes, ⌃⌥⌘P and ⌃⌥⌘R | Yes | | |
| Run your Focus shortcuts | Yes | | |
| Move and resize windows, and put them back | No | Yes | |
| Minimise other windows of the presented app, and bring them back | No | Yes | |
| Detect full-screen windows | No | Yes | |
| Window titles | No | Yes | Yes |
| Pictures of windows in the preview | No, app icons instead | | Yes |
| Test whether a capture leaves the notes window out | No | | Yes |

Restoring stacking order works without Accessibility only app by app. With it, Clearstage raises individual windows.

### Accessibility

Used to move, resize, raise and minimise windows and to read their titles and positions. Clearstage does not read what you type or the contents of your windows.

To revoke: System Settings, Privacy & Security, Accessibility, then turn Clearstage off or remove it. If you revoke it while a scene is live, Restore cannot move windows back. It says so and keeps the record so you can try again after allowing it.

### Screen Recording

Used to read window titles and take still pictures of the chosen windows and up to nine others for the preview. When the speaker notes open, it also takes one very small picture of two test squares it draws, to see whether the capture left one out. Pictures are held in memory. Clearstage does not record video, save pictures or send them anywhere. (The development "lab" build does save pictures and video; it is not the release app.)

To revoke: System Settings, Privacy & Security, Screen Recording (called Screen & System Audio Recording on recent macOS), then turn Clearstage off. macOS may ask you to reopen the app.

macOS 15 is reported to ask you to re-approve Screen Recording about once a month for apps that capture without the system picker. Clearstage captures that way. We have not observed this ourselves.

The release app is signed ad hoc, so macOS may treat a rebuilt or updated copy as a different app and ask for both permissions again.

## Files Clearstage keeps

In `~/Library/Application Support/Clearstage/`:

| File | What it holds |
| --- | --- |
| `session.json` | The record Restore uses, while a session is open or not fully restored |
| `last-session.json` | The most recent finished or dismissed record. It stays until the next one replaces it |
| `scenes.json` | Your scenes, including speaker notes and the apps each one keeps or prefers |
| `reopened.txt` | The identifier of the last session the crash helper reopened |
| `scenes-corrupt-*.json`, `session-corrupt-*.json` | Unreadable files set aside instead of overwritten |

**The session record stores window titles.** Titles can contain document names, email subjects or people's names. With Accessibility or Screen Recording allowed, `session.json` and `last-session.json` hold the titles of the on-screen windows as they were before Prepare, not only the window you presented. They also hold app names and identifiers, window positions, display names, the changes made, and a copy of the scene, including its speaker notes. `last-session.json` is not deleted after a successful Restore. The files are plain JSON and Clearstage does not encrypt them.

macOS preferences (`app.clearstage.Clearstage`) hold the last scene used, the appearance choice and the window position.

"Show in Finder" in Settings opens the data folder.

## Network

Clearstage contains no networking code and has no update check. The only programs it starts are `/usr/bin/shortcuts`, `/usr/bin/open` (to reopen itself after a crash) and a copy of itself. It can ask macOS to open System Settings or another running app.

To check:

```sh
# source: expect no matches
grep -rnE 'URLSession|NWConnection|import Network|WKWebView|https?://|socket\(' app/Sources

# built app: expect no matches
nm -u /Applications/Clearstage.app/Contents/MacOS/Clearstage | grep -iE 'urlsession|nwconnection|cfsocket|cfstream|_socket$|_connect$'

# while running: expect no output
lsof -nP -i -a -c Clearstage
```

A shortcut you attach to a scene is your own and can do whatever it was built to do, including using the network.

## Speaker notes

Notes open in a separate window. Clearstage asks macOS to leave that window out of screen capture, but Apple says apps can no longer rely on this. Treat notes as visible to anyone watching a whole display.

They stay private if you share one other window, or keep the notes on a display you are not sharing. The notes window says which applies, but it only knows how many displays there are. It does not know where you dragged the notes or which display you are sharing. Its capture test describes one capture method on your Mac; your meeting app may differ.

The same applies to Clearstage's live control.

## Focus

macOS gives apps no public way to switch Focus, and Clearstage does not read whether one is on. A scene can instead run two shortcuts you make in Apple's Shortcuts app with "Set Focus": one at Prepare and one at Restore.

Limits:

- A shortcut finishing successfully does not prove that Focus changed.
- Clearstage cannot tell whether a Focus was already on. If the first shortcut ran, Restore runs the second, which may turn off a Focus you set yourself.
- A shortcut that asks questions will stall. Clearstage stops waiting after 20 seconds.
- Focus can sync to your other devices, and some notifications can still break through.
- If either shortcut is missing, the step is skipped.

## Delete everything

1. Restore, then quit Clearstage.
2. Delete Clearstage from Applications.
3. Remove its data and preferences:

```sh
rm -rf ~/Library/Application\ Support/Clearstage
defaults delete app.clearstage.Clearstage
```

4. Remove its permissions:

```sh
tccutil reset Accessibility app.clearstage.Clearstage
tccutil reset ScreenCapture app.clearstage.Clearstage
```

5. Delete any Focus shortcuts you made for it.
6. If you built it from source, remove `~/Library/Caches/clearstage-*`.

Backups such as Time Machine may still hold copies.
