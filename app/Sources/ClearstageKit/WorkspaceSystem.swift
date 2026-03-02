import AppKit
import IOKit.pwr_mgt

struct WindowState: Equatable {
    var frame: CGRect
    var isMinimized: Bool
    var isFullScreen: Bool
}

/// Everything StageEngine asks of macOS. Tests supply their own, so no real app is ever touched.
@MainActor
protocol WorkspaceSystem: AnyObject {
    var onlyBundlePrefix: String? { get }
    var ownPID: pid_t { get }
    var bootTime: Date { get }
    func capabilities() -> Capabilities
    func snapshot() -> WorkspaceSnapshot
    /// Nil when the process is gone. `isHidden` is read fresh.
    func app(pid: pid_t) -> AppInfo?
    func apps(bundleID: String) -> [AppInfo]
    func hide(pid: pid_t)
    func unhide(pid: pid_t)
    func activate(pid: pid_t) async
    func windowExists(_ ref: WindowRef) -> Bool
    func window(_ ref: WindowRef) -> WindowState?
    /// Accessibility only reaches windows on the Space in front, plus minimised ones.
    func isReachable(_ ref: WindowRef) -> Bool
    func findWindow(bundleID: String, title: String) -> WindowRef?
    func setFrame(_ ref: WindowRef, to frame: CGRect) async
    func setMinimized(_ ref: WindowRef, _ minimized: Bool)
    func raise(_ ref: WindowRef)
    func startKeepAwake() -> Bool
    func stopKeepAwake()
    func runShortcut(_ name: String) async -> Bool
    func pause(_ seconds: Double) async
}

@MainActor
final class LiveSystem: WorkspaceSystem {
    private let inspector: WorkspaceInspector
    private var assertion = IOPMAssertionID(0)

    init(inspector: WorkspaceInspector) { self.inspector = inspector }

    var onlyBundlePrefix: String? { inspector.onlyBundlePrefix }
    var ownPID: pid_t { getpid() }
    var bootTime: Date { Host.bootTime }
    func capabilities() -> Capabilities { inspector.capabilities() }
    func snapshot() -> WorkspaceSnapshot { inspector.snapshot() }

    private func running(_ pid: pid_t) -> NSRunningApplication? {
        NSRunningApplication(processIdentifier: pid).flatMap { $0.isTerminated ? nil : $0 }
    }

    private func actionable(_ pid: pid_t) -> NSRunningApplication? {
        running(pid).flatMap { inspector.considers($0) ? $0 : nil }
    }

    func app(pid: pid_t) -> AppInfo? { running(pid).map(WorkspaceInspector.info) }

    func apps(bundleID: String) -> [AppInfo] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter(inspector.considers).map(WorkspaceInspector.info)
    }

    // The Bool these return is not reliable; the engine checks isHidden instead.
    func hide(pid: pid_t) { _ = actionable(pid)?.hide() }
    func unhide(pid: pid_t) { _ = actionable(pid)?.unhide() }

    func activate(pid: pid_t) async {
        if pid == getpid() {
            NSApp?.activate()
            return
        }
        guard let app = actionable(pid), !app.isActive else { return }
        // macOS 14 activation is cooperative: hand over first, then ask.
        NSApp?.yieldActivation(to: app)
        if !app.activate(from: .current, options: []) { _ = app.activate() }
        if await becomesActive(pid) { return }
        if AX.isTrusted {
            AX.setFrontmost(pid)
            if await becomesActive(pid) { return }
        }
        // Reopening an app with no window would make it create one, so only do it for apps showing windows.
        let hasWindow = ServerWindow.list([.optionOnScreenOnly, .excludeDesktopElements])
            .contains { $0.pid == pid && $0.isStageable }
        guard hasWindow, let url = app.bundleURL else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.addsToRecentItems = false
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        _ = await becomesActive(pid)
    }

    private func becomesActive(_ pid: pid_t) async -> Bool {
        for _ in 0..<8 {
            if running(pid)?.isActive == true || NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                return true
            }
            await pause(0.03)
        }
        return false
    }

    private func element(_ ref: WindowRef) -> AXUIElement? {
        guard actionable(ref.pid) != nil else { return nil }
        return inspector.element(for: ref)
    }

    func windowExists(_ ref: WindowRef) -> Bool { ServerWindow.with(id: ref.windowID)?.pid == ref.pid }

    func window(_ ref: WindowRef) -> WindowState? {
        if let element = element(ref), let frame = AX.frame(element) {
            return WindowState(frame: frame, isMinimized: AX.isMinimized(element), isFullScreen: AX.isFullScreen(element))
        }
        guard let server = ServerWindow.with(id: ref.windowID), server.pid == ref.pid else { return nil }
        return WindowState(frame: server.frame, isMinimized: false, isFullScreen: false)
    }

    func isReachable(_ ref: WindowRef) -> Bool { element(ref) != nil }

    func findWindow(bundleID: String, title: String) -> WindowRef? {
        inspector.window(bundleID: bundleID, title: title)
    }

    func setFrame(_ ref: WindowRef, to target: CGRect) async {
        guard let element = element(ref), let start = AX.frame(element) else { return }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let began = Date()
            let duration = 0.22
            while true {
                let t = Date().timeIntervalSince(began) / duration
                if t >= 1 { break }
                let eased = 1 - pow(1 - t, 3)
                func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * eased }
                AX.set(element, position: CGPoint(x: mix(start.minX, target.minX), y: mix(start.minY, target.minY)))
                AX.set(element, size: CGSize(width: mix(start.width, target.width), height: mix(start.height, target.height)))
                await pause(0.016)
            }
        }
        AX.set(element, frame: target)
    }

    func setMinimized(_ ref: WindowRef, _ minimized: Bool) {
        if let element = element(ref) { _ = AX.set(element, minimized: minimized) }
    }

    func raise(_ ref: WindowRef) {
        if let element = element(ref) { AX.raise(element) }
    }

    func startKeepAwake() -> Bool {
        if assertion != 0 { return true }
        let result = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString,
                                                 IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "Clearstage session" as CFString, &assertion)
        return result == kIOReturnSuccess
    }

    func stopKeepAwake() {
        if assertion != 0 { IOPMAssertionRelease(assertion) }
        assertion = 0
    }

    func runShortcut(_ name: String) async -> Bool { await FocusShortcuts.run(name) }

    func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}
