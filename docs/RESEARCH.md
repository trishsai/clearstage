# Research

What macOS and the meeting apps document, and what that means for Clearstage. Checked on 25 December 2026.

Tags: **[Apple]** documented by Apple (web page or SDK header) · **[Vendor]** the product's own page or store listing · **[Dev]** reported by developers or third parties · **[?]** could not confirm. "Inference" means our reasoning, not a sourced fact. Apple support pages show the newest macOS and may differ on 15.x. Nothing here was tested on a device. "Excerpt" means the page would not load and was read only through a search summary.

## 1. macOS built-ins

- **Notifications when mirroring/sharing:** System Settings > Notifications offers "Notifications Off" or "Allow Notifications" [Apple](https://support.apple.com/guide/mac-help/change-notifications-settings-mh40583/mac). Whether it triggers for every meeting app's capture [?].
- **Focus:** Manual or scheduled. With device sync on, toggling on the Mac also toggles your other devices [Apple](https://support.apple.com/guide/mac-help/mchl999b7c1a/mac). Allowed people, apps and time-sensitive items can still break through [Apple](https://support.apple.com/guide/mac-help/mchl613dc43f/mac).
- **Screen-sharing menu bar item:** share the entire screen or one window, and stop sharing [Apple](https://support.apple.com/guide/mac-help/use-video-conferencing-features-on-your-mac-mchlff01c919/mac).
- **Presenter Overlay:** Sonoma 14+ on Apple silicon, chosen from that menu; small or large. It affects your video, not window tidying [Apple](https://support.apple.com/en-us/105117).
- **Stage Manager:** keeps the active app central and others at the side, and can hide desktop items [Apple](https://support.apple.com/guide/mac-help/use-stage-manager-mchl534ba392/mac). Not a privacy boundary (inference).

## 2. API facts

### a. `NSWindow.sharingType = .none` (critical for speaker notes)

**Do not rely on it.**

- **[Apple]** Current docs call `.none` "a legacy constant that macOS no longer uses" and say: "Don't use this value to hide or omit content from being captured." [Source](https://developer.apple.com/documentation/appkit/nswindow/sharingtype-swift.enum/none). The older SDK header text still says contents "may not be read by another process"; treat the web page as current.
- **[Dev]** On **15.4+**, a window with `.none` is reported captured by ScreenCaptureKit; the thread's reply reportedly says there is no public API to prevent capture (seen via search excerpt; author not verified) [Forum](https://developer.apple.com/forums/thread/792152). Others say all of 15+ [Tauri #14200](https://github.com/tauri-apps/tauri/issues/14200).
- **[Dev]** Conflicting: on **26.6.2** (VM) `.none` was hidden from SCScreenshotManager and SCStream display capture, but **visible** to AVCaptureScreenInput and CGDisplayStream. Re-setting `.none` after `.readOnly` silently failed [test](https://github.com/therealharpaljadeja/sidekick/pull/1). On **27.2.1** another test also found it excluded [test](https://github.com/ellaboevans/focal/pull/92).
- **[?]** Behaviour on **14.x** (reported to work [Dev](https://github.com/tauri-apps/tauri/issues/14200)), on 15.0–15.3, and on the 15.6.1 development Mac. Test each meeting app with a second participant.

### b. `NSRunningApplication` hide / unhide / activate

- **[Apple]** `hide()`/`unhide()` "attempt" the action. The docs say true means success [hide](https://developer.apple.com/documentation/appkit/nsrunningapplication/hide()), but the SDK header says `YES` means only that the request "was successfully sent". **Verify with `isHidden` afterwards.**
- **[Dev]** Activating another app with NSRunningApplication needs no Accessibility grant [PR](https://github.com/jonocodes/deckd/pull/271). But one report has `hide()` from another process returning false [issue](https://github.com/anomalyco/rune/issues/9616).
- **[?]** Whether `hide()`/`unhide()` work reliably without Accessibility on 14+. Apple's docs name no permission requirement. Test this early: the core flow depends on it.
- **[Apple]** macOS 14+ activation is cooperative: `activate` does not guarantee activation; the current app should `yieldActivation(to:)` [activate](https://developer.apple.com/documentation/appkit/nsrunningapplication/activate(from:options:)), [yield](https://developer.apple.com/documentation/appkit/nsapplication/yieldactivation(to:)). `.activateIgnoringOtherApps` has no effect from 14 [Apple](https://developer.apple.com/documentation/appkit/nsapplication/activationoptions).
- **[Dev]** Background processes have seen `activate` return true with no effect [issue](https://github.com/kihyun1998/macos_window_toolkit/issues/29).

### c. Accessibility (AX) window control

- **[Apple]** Needs the user to trust the app; check with `AXIsProcessTrustedWithOptions` [docs](https://developer.apple.com/documentation/applicationservices/1459186-axisprocesstrustedwithoptions). Raise is `kAXRaiseAction`, minimise is `kAXMinimizedAttribute`; calls can return `cannotComplete` when the target app is slow, and a messaging timeout can be set [AXUIElement.h](https://developer.apple.com/documentation/applicationservices/axuielement_h).
- **[Apple]** "Use of accessibility APIs in assistive apps" is incompatible with App Sandbox [docs](https://developer.apple.com/documentation/security/protecting-user-data-with-app-sandbox). So no Mac App Store build with AX (inference; DTS answers reportedly agree [forum, excerpt](https://developer.apple.com/forums/thread/789896)).
- **[Dev]** `AXWindows` lists only the current Space; windows on other Spaces can't be reached [issue](https://github.com/fstermann/bouncer/issues/45). Full-screen windows live in their own Space and layout tools skip them [Vendor](https://appish.app/layoutish).
- **[?]** Exact behaviour when setting a size below an app's minimum. Inference: read position/size back after every set.

### d. ScreenCaptureKit and Screen Recording

- **[Apple]** `SCScreenshotManager` (single frames) and the system `SCContentSharingPicker` are macOS 14+ [manager](https://developer.apple.com/documentation/screencapturekit/scscreenshotmanager), [picker](https://developer.apple.com/documentation/screencapturekit/sccontentsharingpicker).
- **[Apple]** Capture needs Screen Recording permission; Apple's sample requires an app restart after granting [sample](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos). Preflight with `CGPreflightScreenCaptureAccess` [docs](https://developer.apple.com/documentation/coregraphics/cgpreflightscreencaptureaccess()).
- **[Dev]** Sequoia re-prompts **monthly** for apps that bypass the system picker (weekly in betas) [MacRumors](https://www.macrumors.com/2024/08/15/macos-sequoia-screen-recording-app-permissions/); this includes ScreenCaptureKit apps [9to5Mac](https://9to5mac.com/2024/08/14/macos-sequoia-screen-recording-prompt-monthly/).
- **[?]** That using the picker avoids the prompt in all cases (the prompt's wording implies it).

### e. Focus

- **[Apple]** `INFocusStatusCenter` (macOS 12+) only **reads** whether you're focused, after authorisation [docs](https://developer.apple.com/documentation/intents/infocusstatuscenter), with a usage-description key; Apple's sample is a communication app using Communication Notifications [sample](https://developer.apple.com/documentation/usernotifications/handling-communication-notifications-and-focus-status-updates).
- **[?]** Whether it requires the communication-notifications entitlement (and so a provisioning profile) on macOS; if so, an ad-hoc build could not use it.
- **[Dev]** No public API sets Focus [Raycast](https://www.raycast.com/kikks/focus-modes). I found none in Apple docs [?].
- **[Apple]** `shortcuts run "Name"` runs a user's shortcut; ones that prompt will block [docs](https://support.apple.com/guide/shortcuts-mac/run-shortcuts-from-the-command-line-apd455c82f02/mac). **[Dev]** A shortcut with "Set Focus" works this way [guide](https://heyfocus.com/blog/how-to-turn-on-mac-focus-mode-from-the-terminal). The user must have the on/off shortcuts, and exit status doesn't prove Focus changed (inference).

### f. Hotkeys, power, signing

- **[Apple]** `RegisterEventHotKey` registers global hotkeys; several apps may register the same one unless exclusive is requested (macOS SDK header `HIToolbox/CarbonEvents.h`; no web page used).
- **[Dev]** It needs no Accessibility permission [library](https://github.com/doom-fish/carbonhotkey-rs). On 15+, Option-only or Option+Shift combinations are refused [forum, excerpt](https://developer.apple.com/forums/thread/763878), [issue](https://github.com/nkmohit/shale/issues/668). (QuickPresent says its hotkeys need Accessibility [Vendor](https://www.quickpresent.app/mac); that is its implementation.)
- **[Apple]** `IOPMAssertionCreateWithName` needs no special privileges [docs](https://developer.apple.com/documentation/iokit/1557134-iopmassertioncreatewithname). Release it on Restore.
- **[Apple]** TCC-style identity rests on code-signing requirements [TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements). **[Dev]** An ad-hoc signature is tied to the build's cdhash, so rebuilds can lose Accessibility and Screen Recording grants; a stable signing identity avoids this [skill notes](https://github.com/spdore/macos-tcc-signing/blob/main/SKILL.md).
- **[Apple]** Un-notarised/unknown-developer apps: try to open, then System Settings > Privacy & Security > **Open Anyway** (available about an hour), enter password [docs](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unidentified-developer-mh40616/mac). **[Dev]** Control-click > Open no longer bypasses this on Sequoia [thread, excerpt](https://discussions.apple.com/thread/255969842).

## 3. Meeting apps

| App | Choices | What leaks |
|---|---|---|
| Zoom | Entire desktop or an app window (several with Shift); Mac setting "Share selected app window only" [Zoom](https://support.zoom.com/hc/en/article?id=zm_kb&sysparm_article=KB0060596), [advanced](https://support.zoom.com/hc/en/article?id=zm_kb&sysparm_article=KB0063824) (read via search excerpts) | Desktop: everything visible. Zoom also has a "silence system notifications while sharing" setting that reportedly doesn't cover everything [Dev](https://trymainspring.com/blog/zoom-screen-share-settings-mac) |
| Google Meet (Chrome) | Tab, window, or entire screen [Google](https://support.google.com/meet/answer/9308856?hl=en&co=GENIE.Platform%3DDesktop) | Page doesn't say which notifications appear [?]. System audio can be included |
| Google Meet (Safari) | Safari prompts to share a window or screen [WebKit report](https://bugs.webkit.org/show_bug.cgi?id=253170) (Dev) | Official option list and tab sharing [?] |
| Teams | Entire screen or a window [Microsoft](https://support.microsoft.com/en-us/teams/meetings/present-content-in-microsoft-teams-meetings) | With audio on, computer sounds **including notifications** are heard [Microsoft](https://support.microsoft.com/en-us/teams/meetings/present-content-in-microsoft-teams-meetings). Admins may restrict full-screen sharing [Q&A](https://learn.microsoft.com/en-us/answers/questions/4375606/how-can-i-share-my-entire-screen-in-a-teams-meetin) |

- With window sharing, other windows and banners are generally outside the frame; with screen sharing they are inside it (inference from ScreenCaptureKit's single-window filter [Apple](https://developer.apple.com/videos/play/wwdc2022/10155/)).
- **[?]** I found no official Zoom, Google or Microsoft statement of which capture API their Mac clients use. One developer asserts current Zoom/Meet/Teams use ScreenCaptureKit, without evidence [Dev](https://github.com/therealharpaljadeja/sidekick/pull/1).

## 4. Implications for Clearstage

1. Never promise speaker notes are invisible. Guarantee them by placement: a display that isn't shared, or a single-window share of another window. Offer a test-share check.
2. Ship unsandboxed, outside the App Store.
3. Treat every action as a request: read back `isHidden`, position, size, minimised state; show failures.
4. Preflight should flag full-screen and other-Space windows as "cannot manage".
5. Persist the pre-Prepare snapshot to disk before changing anything, so Restore survives a crash. Restore only what Clearstage changed.
6. Core hide/unhide should work with no permissions; ask for Accessibility only for window layout, Screen Recording only for thumbnails or capture checks.
7. Focus is optional, via user-created Shortcuts; warn that it can sync to other devices. Otherwise point to the built-in mirroring/sharing setting.
8. Default hotkeys should include Command or Control.
9. Use a stable signing identity during development; document Open Anyway.
