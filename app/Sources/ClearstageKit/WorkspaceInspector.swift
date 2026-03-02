import AppKit
import CoreGraphics

/// A window as the window server describes it.
struct ServerWindow {
    var id: CGWindowID
    var pid: pid_t
    var layer: Int
    var alpha: Double
    var frame: CGRect
    var title: String?

    init?(_ d: [String: Any]) {
        guard let id = d[kCGWindowNumber as String] as? CGWindowID,
              let pid = d[kCGWindowOwnerPID as String] as? pid_t,
              let bounds = d[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
        self.id = id
        self.pid = pid
        self.frame = frame
        layer = d[kCGWindowLayer as String] as? Int ?? 0
        alpha = d[kCGWindowAlpha as String] as? Double ?? 1
        title = (d[kCGWindowName as String] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// An ordinary window of a size someone could present.
    var isStageable: Bool { layer == 0 && alpha > 0 && frame.width >= 80 && frame.height >= 60 }

    static func list(_ options: CGWindowListOption, relativeTo id: CGWindowID = kCGNullWindowID) -> [ServerWindow] {
        let raw = CGWindowListCopyWindowInfo(options, id) as? [[String: Any]] ?? []
        return raw.compactMap(ServerWindow.init)
    }

    /// Also finds windows that are hidden or minimised, which `.optionIncludingWindow` does not.
    static func with(id: CGWindowID) -> ServerWindow? {
        var ids: [UnsafeRawPointer?] = [UnsafeRawPointer(bitPattern: UInt(id))]
        guard let array = CFArrayCreate(nil, &ids, 1, nil),
              let raw = CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]] else { return nil }
        return raw.compactMap(ServerWindow.init).first { $0.id == id }
    }
}

@MainActor
public final class WorkspaceInspector {
    let onlyBundlePrefix: String?
    /// Once a window has been identified, the same element is reused, so two look-alike windows cannot swap.
    private var elements: [CGWindowID: AXUIElement] = [:]

    public init(onlyBundlePrefix: String? = ProcessInfo.processInfo.environment["CLEARSTAGE_ONLY_BUNDLE_PREFIX"]) {
        self.onlyBundlePrefix = onlyBundlePrefix.flatMap { $0.isEmpty ? nil : $0 }
    }

    public func snapshot() -> WorkspaceSnapshot {
        var owners: [pid_t: NSRunningApplication?] = [:]
        func owner(_ pid: pid_t) -> NSRunningApplication? {
            if let cached = owners[pid] { return cached }
            let app = NSRunningApplication(processIdentifier: pid).flatMap { considers($0) ? $0 : nil }
            owners[pid] = app
            return app
        }

        var windows: [WindowInfo] = []
        for server in ServerWindow.list([.optionOnScreenOnly, .excludeDesktopElements]) where server.isStageable {
            guard let app = owner(server.pid) else { continue }
            windows.append(WindowInfo(id: server.id, pid: server.pid, bundleID: app.bundleIdentifier,
                                      appName: app.localizedName ?? "App", title: server.title, frame: server.frame))
        }
        fillTitles(&windows)

        let apps = NSWorkspace.shared.runningApplications.filter(considers).map(Self.info)
        let front = NSWorkspace.shared.frontmostApplication
        let frontPID = front.flatMap { $0.processIdentifier == getpid() || considers($0) ? $0.processIdentifier : nil }
        return WorkspaceSnapshot(windows: windows, apps: apps, displays: Self.displays(), frontmostPID: frontPID)
    }

    public func capabilities() -> Capabilities {
        Capabilities(accessibility: AX.isTrusted, screenRecording: CGPreflightScreenCaptureAccess())
    }

    public func isFullScreen(_ w: WindowInfo) -> Bool? {
        guard AX.isTrusted, let element = element(for: WindowRef(w)) else { return nil }
        return AX.isFullScreen(element)
    }

    /// Regular (Dock) apps other than Clearstage, limited to the prefix when one is set.
    func considers(_ app: NSRunningApplication) -> Bool {
        guard app.activationPolicy == .regular, app.processIdentifier != getpid(), !app.isTerminated else { return false }
        if let own = Bundle.main.bundleIdentifier, app.bundleIdentifier == own { return false }
        return allows(app.bundleIdentifier)
    }

    func allows(_ bundleID: String?) -> Bool {
        guard let prefix = onlyBundlePrefix else { return true }
        return bundleID?.hasPrefix(prefix) ?? false
    }

    static func info(_ app: NSRunningApplication) -> AppInfo {
        AppInfo(pid: app.processIdentifier, bundleID: app.bundleIdentifier,
                name: app.localizedName ?? "App", isHidden: app.isHidden)
    }

    private static func displays() -> [DisplayInfo] {
        // AppKit measures from the bottom of the primary display; everything here measures from its top.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height) }
        return NSScreen.screens.map { screen in
            let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
            return DisplayInfo(id: id, name: screen.localizedName, frame: flip(screen.frame),
                               visibleFrame: flip(screen.visibleFrame), isMain: CGDisplayIsMain(id) != 0)
        }
    }

    // MARK: Matching window server windows to Accessibility elements

    private func fillTitles(_ windows: inout [WindowInfo]) {
        guard AX.isTrusted else { return }
        for (pid, group) in Dictionary(grouping: windows, by: \.pid) {
            match(group.map { ($0.id, $0.frame, $0.title) }, pid: pid)
        }
        for i in windows.indices where windows[i].title == nil {
            windows[i].title = elements[windows[i].id].flatMap(AX.title).flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    /// `wanted` is front to back, the order Accessibility also lists windows in, which settles ties.
    private func match(_ wanted: [(id: CGWindowID, frame: CGRect, title: String?)], pid: pid_t) {
        var free = AX.windows(of: pid)
        var unmatched: [(id: CGWindowID, frame: CGRect, title: String?)] = []
        for window in wanted {
            if let known = elements[window.id], let i = free.firstIndex(where: { CFEqual($0, known) }) {
                free.remove(at: i)
            } else {
                elements[window.id] = nil
                unmatched.append(window)
            }
        }
        // Windows identified earlier but not asked about now are not up for grabs either.
        free.removeAll { candidate in elements.values.contains { CFEqual($0, candidate) } }

        let frames = free.map { AX.frame($0) }
        var taken = Set<Int>()
        for window in unmatched {
            let near = free.indices.filter { !taken.contains($0) && (frames[$0]?.isClose(to: window.frame) ?? false) }
            let titled = near.first { window.title != nil && AX.title(free[$0]) == window.title }
            guard let pick = titled ?? near.first else { continue }
            taken.insert(pick)
            elements[window.id] = free[pick]
        }
    }

    func element(for ref: WindowRef) -> AXUIElement? {
        guard AX.isTrusted else { return nil }
        if let known = elements[ref.windowID] {
            var pid: pid_t = 0
            if AXUIElementGetPid(known, &pid) == .success, pid == ref.pid, AX.frame(known) != nil { return known }
            elements[ref.windowID] = nil
        }
        guard let server = ServerWindow.with(id: ref.windowID), server.pid == ref.pid else { return nil }
        match([(server.id, server.frame, server.title ?? ref.title)], pid: ref.pid)
        return elements[ref.windowID]
    }

    /// Finds a window by title after its id and process have gone.
    func window(bundleID: String, title: String) -> WindowRef? {
        guard allows(bundleID) else { return nil }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) where considers(app) {
            let pid = app.processIdentifier
            let server = ServerWindow.list(.optionAll).filter { $0.pid == pid && $0.isStageable }
            func ref(_ id: CGWindowID) -> WindowRef {
                WindowRef(windowID: id, pid: pid, bundleID: bundleID, appName: app.localizedName ?? "App", title: title)
            }
            if let found = server.first(where: { $0.title == title }) { return ref(found.id) }
            guard AX.isTrusted else { continue }
            for element in AX.windows(of: pid) where AX.title(element) == title {
                guard let frame = AX.frame(element),
                      let found = server.first(where: { $0.frame.isClose(to: frame) }) else { continue }
                elements[found.id] = element
                return ref(found.id)
            }
        }
        return nil
    }
}
