import CoreGraphics
import Foundation
import XCTest
@testable import ClearstageKit

/// A pretend Mac: apps, windows in stacking order, and the ways real apps misbehave.
@MainActor
final class FakeSystem: WorkspaceSystem {
    struct App {
        var pid: pid_t
        var bundleID: String
        var name: String
        var hidden = false
        var refusesHide = false
        var refusesUnhide = false
    }
    struct Window {
        var id: CGWindowID
        var pid: pid_t
        var title: String
        var frame: CGRect
        var minimised = false
        var fullScreen = false
        var refusesSize = false
        var refusesMove = false
        var onAnotherSpace = false
    }

    var apps: [App] = []
    var windows: [Window] = []   // front to back
    var frontPID: pid_t?
    var trusted = true
    /// Whether bringing an app forward also goes to the Space its windows are on.
    var activationChangesSpace = true
    var displays = [DisplayInfo(id: 1, name: "Built-in Display", frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                visibleFrame: CGRect(x: 0, y: 38, width: 1512, height: 900), isMain: true)]
    var onlyBundlePrefix: String?
    let ownPID = getpid()
    var bootTime = Host.bootTime
    var log: [String] = []
    var awake = false
    var shortcutResults: [String: Bool] = [:]
    /// Runs just before anything changes.
    var willChange: ((String) -> Void)?

    private func act(_ what: String) {
        willChange?(what)
        log.append(what)
    }

    private func allows(_ id: String) -> Bool { onlyBundlePrefix.map(id.hasPrefix) ?? true }

    func capabilities() -> Capabilities { Capabilities(accessibility: trusted, screenRecording: false) }

    func snapshot() -> WorkspaceSnapshot {
        let visible = windows.compactMap { w -> WindowInfo? in
            guard let a = apps.first(where: { $0.pid == w.pid }), !a.hidden, !w.minimised, allows(a.bundleID) else { return nil }
            return info(w, a)
        }
        let listed = apps.filter { allows($0.bundleID) }.map(appInfo)
        let front = frontPID.flatMap { pid in pid == ownPID || listed.contains { $0.pid == pid } ? pid : nil }
        return WorkspaceSnapshot(windows: visible, apps: listed, displays: displays, frontmostPID: front)
    }

    private func info(_ w: Window, _ a: App) -> WindowInfo {
        WindowInfo(id: w.id, pid: w.pid, bundleID: a.bundleID, appName: a.name, title: w.title, frame: w.frame)
    }
    private func appInfo(_ a: App) -> AppInfo {
        AppInfo(pid: a.pid, bundleID: a.bundleID, name: a.name, isHidden: a.hidden)
    }

    func app(pid: pid_t) -> AppInfo? { apps.first { $0.pid == pid }.map(appInfo) }
    func apps(bundleID: String) -> [AppInfo] { apps.filter { $0.bundleID == bundleID }.map(appInfo) }

    private func index(_ pid: pid_t) -> Int? { apps.firstIndex { $0.pid == pid } }

    func hide(pid: pid_t) {
        guard let i = index(pid) else { return }
        act("hide \(apps[i].name)")
        guard !apps[i].refusesHide else { return }
        apps[i].hidden = true
        if frontPID == pid { frontPID = snapshot().windows.first?.pid }
    }

    func unhide(pid: pid_t) {
        guard let i = index(pid) else { return }
        act("unhide \(apps[i].name)")
        if !apps[i].refusesUnhide { apps[i].hidden = false }
    }

    func activate(pid: pid_t) async {
        if pid == ownPID { frontPID = pid; return }
        guard let i = index(pid) else { return }
        act("activate \(apps[i].name)")
        apps[i].hidden = false
        windows = windows.filter { $0.pid == pid } + windows.filter { $0.pid != pid }
        frontPID = pid
        if activationChangesSpace { for w in windows.indices where windows[w].pid == pid { windows[w].onAnotherSpace = false } }
    }

    func isReachable(_ ref: WindowRef) -> Bool { trusted && windows.contains { $0.id == ref.windowID && !$0.onAnotherSpace } }

    func raise(_ ref: WindowRef) {
        guard trusted, let i = windows.firstIndex(where: { $0.id == ref.windowID }) else { return }
        windows.insert(windows.remove(at: i), at: 0)
    }

    func windowExists(_ ref: WindowRef) -> Bool { windows.contains { $0.id == ref.windowID && $0.pid == ref.pid } }

    func window(_ ref: WindowRef) -> WindowState? {
        windows.first { $0.id == ref.windowID && $0.pid == ref.pid }
            .map { WindowState(frame: $0.frame, isMinimized: $0.minimised, isFullScreen: $0.fullScreen) }
    }

    func findWindow(bundleID: String, title: String) -> WindowRef? {
        for a in apps where a.bundleID == bundleID {
            if let w = windows.first(where: { $0.pid == a.pid && $0.title == title }) { return WindowRef(info(w, a)) }
        }
        return nil
    }

    func setFrame(_ ref: WindowRef, to frame: CGRect) async {
        guard isReachable(ref), let i = windows.firstIndex(where: { $0.id == ref.windowID }) else { return }
        act("move \(windows[i].title)")
        guard !windows[i].refusesMove else { return }
        windows[i].frame.origin = frame.origin
        if !windows[i].refusesSize { windows[i].frame.size = frame.size }
    }

    func setMinimized(_ ref: WindowRef, _ minimised: Bool) {
        guard isReachable(ref), let i = windows.firstIndex(where: { $0.id == ref.windowID }) else { return }
        act("\(minimised ? "minimise" : "unminimise") \(windows[i].title)")
        windows[i].minimised = minimised
    }

    func startKeepAwake() -> Bool { act("awake on"); awake = true; return true }
    func stopKeepAwake() { act("awake off"); awake = false }

    func runShortcut(_ name: String) async -> Bool {
        act("shortcut \(name)")
        return shortcutResults[name] ?? true
    }

    func pause(_ seconds: Double) async { await Task.yield() }

    // MARK: Changes the person makes behind Clearstage's back

    func quit(_ name: String) {
        let pids = Set(apps.filter { $0.name == name }.map(\.pid))
        apps.removeAll { pids.contains($0.pid) }
        windows.removeAll { pids.contains($0.pid) }
    }
    func app(named name: String) -> App { apps.first { $0.name == name }! }
    func window(titled title: String) -> Window { windows.first { $0.title == title }! }
    func edit(_ title: String, _ change: (inout Window) -> Void) {
        change(&windows[windows.firstIndex { $0.title == title }!])
    }
    func editApp(_ name: String, _ change: (inout App) -> Void) {
        change(&apps[apps.firstIndex { $0.name == name }!])
    }

    /// Keynote with two windows in front, then Mail and Notes; Zoom running; Music already hidden.
    static func standard() -> FakeSystem {
        let s = FakeSystem()
        s.apps = [
            App(pid: 101, bundleID: "com.apple.iWork.Keynote", name: "Keynote"),
            App(pid: 102, bundleID: "com.apple.mail", name: "Mail"),
            App(pid: 103, bundleID: "com.apple.Notes", name: "Notes"),
            App(pid: 104, bundleID: "us.zoom.xos", name: "Zoom"),
            App(pid: 105, bundleID: "com.apple.Music", name: "Music", hidden: true),
        ]
        s.windows = [
            Window(id: 2, pid: 102, title: "Inbox", frame: CGRect(x: 40, y: 60, width: 700, height: 500)),
            Window(id: 1, pid: 101, title: "Deck", frame: CGRect(x: 100, y: 100, width: 800, height: 600)),
            Window(id: 3, pid: 101, title: "Draft", frame: CGRect(x: 200, y: 150, width: 640, height: 480)),
            Window(id: 4, pid: 103, title: "Private notes", frame: CGRect(x: 300, y: 200, width: 500, height: 400)),
            Window(id: 5, pid: 104, title: "Meeting", frame: CGRect(x: 900, y: 80, width: 400, height: 300)),
            Window(id: 6, pid: 105, title: "Library", frame: CGRect(x: 0, y: 38, width: 900, height: 600)),
        ]
        s.frontPID = 102
        return s
    }

    /// What a person would call the workspace, for before-and-after comparisons.
    var picture: [String] {
        apps.map { "\($0.name) hidden=\($0.hidden)" }.sorted()
            + windows.map { "\($0.title) \($0.frame) min=\($0.minimised)" }
    }
}

@MainActor
final class FakeSurface: StageSurface {
    var isShown = false
    var frames: [CGRect] = []
    var willPresent: (() -> Void)?
    func present(tone: BackdropTone, around frames: [CGRect], display: DisplayInfo?) {
        willPresent?()
        isShown = true
        self.frames = frames
    }
    func update(around frames: [CGRect]) { self.frames = frames }
    func dismiss() { isShown = false }
}

func temporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("clearstage-tests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
