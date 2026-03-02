import CoreGraphics
import Foundation

/// Notices apps that appear next to the presented window after Prepare: a newly opened
/// app, or a hidden one that came back. It only reports. Hiding is the presenter's choice.
public struct Arrivals: Sendable {
    /// Apps that were showing when things last settled, so nobody is told about them again.
    private var known: Set<pid_t>
    public init(settled: WorkspaceSnapshot) { known = Set(settled.windows.map(\.pid)) }

    public mutating func ignore(_ pid: pid_t) { known.insert(pid) }

    /// The frontmost newcomer on the stage display, if there is one.
    public mutating func newcomer(in now: WorkspaceSnapshot, session: StageSession) -> AppInfo? {
        let showing = Set(now.windows.map(\.pid))
        known.formIntersection(showing)   // one that leaves and returns counts as new
        let stage = Set(session.stage.map(\.pid))
        let stageIDs = Set(session.stage.map(\.windowID))
        let display = Self.display(of: now.windows.first { stageIDs.contains($0.id) }?.frame, in: now.displays)
        for w in now.windows where !known.contains(w.pid) && !stage.contains(w.pid) {
            if let b = w.bundleID, Preflight.meetingBundleIDs.contains(b) || session.scene.keepBundleIDs.contains(b) { continue }
            if Preflight.looksLikeCall(w) { continue }
            if let display, !display.frame.intersects(w.frame) { continue }
            if let app = now.apps.first(where: { $0.pid == w.pid }) { return app }
        }
        return nil
    }
    private static func display(of frame: CGRect?, in all: [DisplayInfo]) -> DisplayInfo? {
        guard let frame else { return nil }
        func shared(_ d: DisplayInfo) -> CGFloat { let i = d.frame.intersection(frame); return i.isNull ? 0 : i.width * i.height }
        return all.max { shared($0) < shared($1) }
    }
}

extension RestoreReport {
    /// Distinct things put back. An app hidden twice in one scene is still one app.
    public var returned: (apps: Int, windows: Int) {
        var apps = Set<pid_t>(), windows = Set<CGWindowID>()
        for e in entries where e.state == .restored {
            switch e.change {
            case .hidApp(let a): apps.insert(a.pid)
            case .movedWindow(let w, _, _), .minimizedWindow(let w): windows.insert(w.windowID)
            default: break
            }
        }
        return (apps.count, windows.count)
    }
}
