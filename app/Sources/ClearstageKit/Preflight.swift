import CoreGraphics
import Foundation

public enum Preflight {
    /// Never hidden: hiding one can get in the way of a call that is already running.
    public static let meetingBundleIDs: Set<String> = [
        "us.zoom.xos", "com.microsoft.teams2", "com.microsoft.teams", "com.cisco.webexmeetingsapp",
    ]
    static let finderBundleID = "com.apple.finder"
    static let lowBatteryPercent = 20
    static let focusSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension")

    /// A browser window holding the call itself must not be minimised along with the presenter's other windows.
    /// Browsers only tell us the title of the tab in front, so this is a best effort.
    static func looksLikeCall(_ window: WindowInfo) -> Bool {
        guard let title = window.title else { return false }
        return title.hasPrefix("Meet - ") || title.hasPrefix("Meet – ") || title.hasPrefix("Meet: ")
            || title.contains("Google Meet") || title.contains("Microsoft Teams") || title.contains("Zoom Meeting")
    }

    public static func report(scene: StageScene, selection: [WindowInfo], workspace: WorkspaceSnapshot,
                              capabilities: Capabilities, exemptBundleIDs: Set<String> = [],
                              fullScreenWindowIDs: Set<CGWindowID> = [],
                              availableShortcuts: Set<String>? = nil,
                              battery: BatteryState? = BatteryState.current()) -> PreflightReport {
        let onScreen = Set(workspace.windows.map(\.id))
        let present = selection.filter { onScreen.contains($0.id) }
        let selectedIDs = Set(selection.map(\.id))
        let selectedPIDs = Set(present.map(\.pid))
        let others = workspace.windows.filter { selectedPIDs.contains($0.pid) && !selectedIDs.contains($0.id) }
        let siblings = others.filter { !looksLikeCall($0) }
        let meetingApps = workspace.apps.filter { $0.bundleID.map(meetingBundleIDs.contains) ?? false }
        let stageDisplay = present.first.flatMap { StageGeometry.display(for: $0.frame, in: workspace.displays) }

        var actions: [PlannedAction] = []
        var findings: [Finding] = []

        if !present.isEmpty {
            let names = list(unique(present.map(\.appName)))
            actions.append(PlannedAction(
                kind: .bringForward, title: "Bring \(names) to the front",
                detail: siblings.isEmpty || capabilities.accessibility
                    ? "The window you chose goes on top."
                    : "macOS picks which window of the app comes first."))
        }

        if scene.hideOtherApps {
            let exempt = exemptBundleIDs.union(scene.keepBundleIDs).union(meetingBundleIDs)
            if let action = hideAction(workspace: workspace, selectedPIDs: Set(selection.map(\.pid)),
                                       exempt: exempt, meetingApps: meetingApps) {
                actions.append(action)
            }
        }

        if let call = others.first(where: looksLikeCall) {
            findings.append(Finding(id: "call", certainty: .confirmedIssue, title: "Your call stays visible",
                                    detail: "The \(call.appName) window “\(call.title ?? "")” looks like a call, so it is not minimised. Share one window to keep it out of view."))
        }

        if scene.minimizeSiblingWindows, !siblings.isEmpty {
            let apps = unique(siblings.map(\.appName))
            let noun = siblings.count == 1 ? "window" : "windows"
            actions.append(PlannedAction(
                kind: .minimizeSiblings,
                title: apps.count == 1 ? "Minimise \(siblings.count) other \(apps[0]) \(noun)"
                                       : "Minimise \(siblings.count) other \(noun)",
                detail: capabilities.accessibility ? "They come back when you restore."
                                                   : "Needs Accessibility access.",
                readiness: capabilities.accessibility ? .ready : .needs(.accessibility)))
            if !capabilities.accessibility {
                findings.append(Finding(
                    id: "siblings", certainty: .confirmedIssue,
                    title: siblings.count == 1 ? "Another \(list(apps)) window will stay visible"
                                               : "Other \(list(apps)) windows will stay visible",
                    detail: "Clearstage needs Accessibility access to minimise them.",
                    permission: .accessibility))
            }
        }

        if scene.layout != .keep, let display = stageDisplay,
           let action = arrangeAction(layout: scene.layout, windows: present, display: display,
                                      workspace: workspace, capabilities: capabilities,
                                      fullScreen: fullScreenWindowIDs) {
            actions.append(action)
        }

        if scene.cleanDesktop {
            actions.append(PlannedAction(
                kind: .cleanDesktop, title: "Cover the desktop",
                detail: "A plain backdrop goes behind your windows. Your files stay where they are."))
        }

        if scene.keepAwake {
            actions.append(PlannedAction(
                kind: .keepAwake, title: "Keep the Mac awake",
                detail: "The display stays on until you restore."))
        }

        if case let .shortcuts(on, off) = scene.focus, !on.isEmpty, !off.isEmpty {
            let missing = availableShortcuts.map { have in [on, off].filter { !have.contains($0) } } ?? []
            actions.append(PlannedAction(
                kind: .focusShortcut, title: "Run your shortcut “\(on)”",
                detail: missing.isEmpty
                    ? "Restoring runs “\(off)”."
                    : "Skipped. \(list(unique(missing).map { "“\($0)”" })) is not in Shortcuts.",
                readiness: missing.isEmpty ? .ready : .unavailable))
            for name in unique(missing) {
                findings.append(Finding(
                    id: "shortcut-missing-\(name)", certainty: .confirmedIssue,
                    title: "Shortcut “\(name)” was not found",
                    detail: "Choose it again in this scene, or recreate it in Shortcuts."))
            }
        }

        // Findings about the chosen windows.
        for window in selection {
            if !onScreen.contains(window.id) {
                findings.append(Finding(
                    id: "window-gone-\(window.id)", certainty: .confirmedIssue,
                    title: "\(window.appName) window is not on screen",
                    detail: "It was closed, hidden or moved to another Space. Choose a window again."))
            } else if fullScreenWindowIDs.contains(window.id) {
                findings.append(Finding(
                    id: "fullscreen-\(window.id)", certainty: .confirmedIssue,
                    title: "\(window.appName) is in full screen",
                    detail: "It cannot be moved or resized. Leave full screen to arrange it."))
            } else {
                findings.append(Finding(
                    id: "window-ready-\(window.id)", certainty: .confirmedOK,
                    title: "\(window.appName) window is on this Space",
                    detail: window.title.flatMap { $0.isEmpty ? nil : $0 } ?? "It is on screen now."))
            }
        }

        if workspace.displays.count > 1 {
            let names = list(workspace.displays.map(\.name))
            let stage = stageDisplay.map { "The stage is on \($0.name). " } ?? ""
            findings.append(Finding(
                id: "displays", certainty: .confirmedIssue,
                title: "\(workspace.displays.count) displays are connected",
                detail: "\(names). \(stage)Check which one you share."))
        }

        if let battery, battery.onBattery, battery.percent <= lowBatteryPercent {
            findings.append(Finding(
                id: "battery", certainty: .confirmedIssue,
                title: "Battery is at \(battery.percent)%",
                detail: "Plug in before a long session."))
        }

        for app in meetingApps {
            findings.append(Finding(
                id: "meeting-\(app.pid)", certainty: .confirmedOK,
                title: "\(app.name) is running",
                detail: "It will be left alone."))
        }

        findings.append(Finding(
            id: "focus-state", certainty: .cannotInspect,
            title: "Focus",
            detail: "macOS does not tell Clearstage whether a Focus is on. You can check in System Settings.",
            settingsURL: focusSettingsURL))
        findings.append(Finding(
            id: "broadcast", certainty: .cannotInspect,
            title: "What others see",
            detail: "Clearstage cannot see what your meeting app sends. Its own preview shows that."))

        return PreflightReport(scene: scene, selection: selection, actions: actions, findings: findings)
    }

    private static func hideAction(workspace: WorkspaceSnapshot, selectedPIDs: Set<pid_t>,
                                   exempt: Set<String>, meetingApps: [AppInfo]) -> PlannedAction? {
        // Front to back, so apps the user can see come first.
        var order: [pid_t: Int] = [:]
        for (index, window) in workspace.windows.enumerated() where order[window.pid] == nil {
            order[window.pid] = index
        }
        let apps = workspace.apps.filter { app in
            if app.isHidden || selectedPIDs.contains(app.pid) { return false }
            if let id = app.bundleID, exempt.contains(id) { return false }
            // Finder is always running; only worth hiding when it has a window open.
            if app.bundleID == finderBundleID { return order[app.pid] != nil }
            return true
        }.sorted {
            let a = order[$0.pid] ?? .max, b = order[$1.pid] ?? .max
            return a != b ? a < b : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        guard !apps.isEmpty else { return nil }

        let visible = apps.filter { order[$0.pid] != nil }
        let background = apps.count - visible.count
        let count = visible.isEmpty ? apps.count : visible.count

        var shown = (visible.isEmpty ? apps : visible).map(\.name)
        if shown.count > 4 { shown = Array(shown.prefix(3)) + ["\(shown.count - 3) more"] }
        var detail = "\(list(shown))."
        if visible.isEmpty {
            detail += " No windows are on screen now."
        } else if background > 0 {
            detail += " Also \(background) \(background == 1 ? "app" : "apps") with no window on screen."
        }
        for app in meetingApps {
            detail += " \(app.name) is left alone."
        }
        return PlannedAction(kind: .hideApps, title: "Hide \(count) \(count == 1 ? "app" : "apps")",
                             detail: detail, apps: apps)
    }

    private static func arrangeAction(layout: StageLayout, windows: [WindowInfo], display: DisplayInfo,
                                      workspace: WorkspaceSnapshot, capabilities: Capabilities,
                                      fullScreen: Set<CGWindowID>) -> PlannedAction? {
        let all = StageGeometry.frames(for: layout, windows: windows, displays: workspace.displays)
        let current = Dictionary(workspace.windows.map { ($0.id, $0.frame) }, uniquingKeysWith: { a, _ in a })
        let needed = all.filter { id, target in current[id].map { !$0.isClose(to: target) } ?? false }
        guard !needed.isEmpty else { return nil }

        let arranged = windows.filter { needed[$0.id] != nil }
        let targets = needed.filter { !fullScreen.contains($0.key) }
        let movable = arranged.filter { targets[$0.id] != nil }
        let subjects = movable.isEmpty ? arranged : movable
        let name = list(unique(subjects.map(\.appName)))

        let title: String
        switch layout {
        case .fill: title = "Fill \(display.name) with \(name)"
        case .widescreen: title = "Set \(name) to 16:9 on \(display.name)"
        case .sideBySide where subjects.count > 1: title = "Place \(name) side by side on \(display.name)"
        default: title = "Centre \(name) on \(display.name)"
        }

        if targets.isEmpty {
            return PlannedAction(kind: .arrange, title: title, detail: "A full screen window cannot be moved.",
                                 readiness: .unavailable)
        }
        return PlannedAction(
            kind: .arrange, title: title,
            detail: capabilities.accessibility ? "Restoring puts it back where it was." : "Needs Accessibility access.",
            readiness: capabilities.accessibility ? .ready : .needs(.accessibility),
            targets: targets)
    }

    private static func unique(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }

    static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}
