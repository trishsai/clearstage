import CoreGraphics
import Foundation

// The shared vocabulary of the app. Frames everywhere are global, top-left-origin
// points (the CGWindowList / Accessibility convention), never AppKit's bottom-left.

// MARK: Workspace

public struct WindowInfo: Identifiable, Hashable, Codable, Sendable {
    public var id: CGWindowID
    public var pid: pid_t
    public var bundleID: String?
    public var appName: String
    /// Nil when macOS will not tell us the title (no Screen Recording or Accessibility access).
    public var title: String?
    public var frame: CGRect
    public init(id: CGWindowID, pid: pid_t, bundleID: String?, appName: String, title: String?, frame: CGRect) {
        self.id = id; self.pid = pid; self.bundleID = bundleID
        self.appName = appName; self.title = title; self.frame = frame
    }
}

public struct AppInfo: Identifiable, Hashable, Codable, Sendable {
    public var id: pid_t { pid }
    public var pid: pid_t
    public var bundleID: String?
    public var name: String
    public var isHidden: Bool
    public init(pid: pid_t, bundleID: String?, name: String, isHidden: Bool) {
        self.pid = pid; self.bundleID = bundleID; self.name = name; self.isHidden = isHidden
    }
}

public struct DisplayInfo: Identifiable, Hashable, Codable, Sendable {
    public var id: CGDirectDisplayID
    public var name: String
    public var frame: CGRect
    /// Excludes the menu bar and Dock.
    public var visibleFrame: CGRect
    public var isMain: Bool
    public init(id: CGDirectDisplayID, name: String, frame: CGRect, visibleFrame: CGRect, isMain: Bool) {
        self.id = id; self.name = name; self.frame = frame; self.visibleFrame = visibleFrame; self.isMain = isMain
    }
}

public struct WorkspaceSnapshot: Codable, Sendable {
    /// On-screen, normal-level windows on the current Space, front to back.
    public var windows: [WindowInfo]
    /// Regular (Dock) apps, Clearstage excluded.
    public var apps: [AppInfo]
    public var displays: [DisplayInfo]
    public var frontmostPID: pid_t?
    public init(windows: [WindowInfo], apps: [AppInfo], displays: [DisplayInfo], frontmostPID: pid_t?) {
        self.windows = windows; self.apps = apps; self.displays = displays; self.frontmostPID = frontmostPID
    }
}

// MARK: Scenes

public enum StageLayout: String, Codable, CaseIterable, Sendable {
    case keep        // leave it where it is
    case centered    // centred, about 82% of the visible area
    case fill        // fills the visible area
    case widescreen  // largest centred 16:9 frame, for recordings
    case sideBySide  // two selected windows share the visible area; one window behaves as centered
}

public enum BackdropTone: String, Codable, CaseIterable, Sendable { case mist, paper, ink }

public enum FocusHandling: Codable, Hashable, Sendable {
    case leave
    /// Show the user where the setting is. Clearstage changes nothing.
    case guide
    /// Run the user's own Shortcuts, which contain Apple's "Set Focus" action.
    case shortcuts(on: String, off: String)
}

public struct StageScene: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var symbol: String
    public var layout: StageLayout
    public var hideOtherApps: Bool
    /// Minimise other windows of the app being presented (needs Accessibility).
    public var minimizeSiblingWindows: Bool
    public var cleanDesktop: Bool
    public var backdrop: BackdropTone
    public var keepAwake: Bool
    public var focus: FocusHandling
    /// Apps this scene never hides.
    public var keepBundleIDs: [String]
    /// Remembered so the scene can preselect the right app next time.
    public var preferredBundleID: String?
    public var showNotes: Bool
    public var notes: String
    /// Nil counts up.
    public var targetMinutes: Int?
    public var isBuiltIn: Bool

    public init(id: UUID = UUID(), name: String, symbol: String, layout: StageLayout = .centered,
                hideOtherApps: Bool = true, minimizeSiblingWindows: Bool = true, cleanDesktop: Bool = true,
                backdrop: BackdropTone = .mist, keepAwake: Bool = true, focus: FocusHandling = .guide,
                keepBundleIDs: [String] = [], preferredBundleID: String? = nil, showNotes: Bool = false,
                notes: String = "", targetMinutes: Int? = nil, isBuiltIn: Bool = false) {
        self.id = id; self.name = name; self.symbol = symbol; self.layout = layout
        self.hideOtherApps = hideOtherApps; self.minimizeSiblingWindows = minimizeSiblingWindows
        self.cleanDesktop = cleanDesktop; self.backdrop = backdrop; self.keepAwake = keepAwake
        self.focus = focus; self.keepBundleIDs = keepBundleIDs; self.preferredBundleID = preferredBundleID
        self.showNotes = showNotes; self.notes = notes; self.targetMinutes = targetMinutes; self.isBuiltIn = isBuiltIn
    }

    public static let defaults: [StageScene] = [
        StageScene(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, name: "Quick Share",
                   symbol: "rectangle.on.rectangle", isBuiltIn: true),
        StageScene(id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!, name: "Product demo",
                   symbol: "cursorarrow.rays", layout: .fill, showNotes: true, targetMinutes: 20),
        StageScene(id: UUID(uuidString: "00000000-0000-4000-8000-000000000003")!, name: "Class",
                   symbol: "graduationcap", layout: .fill, backdrop: .paper, showNotes: true, targetMinutes: 50),
        StageScene(id: UUID(uuidString: "00000000-0000-4000-8000-000000000004")!, name: "Recording",
                   symbol: "record.circle", layout: .widescreen, backdrop: .ink),
    ]
}

// MARK: Permissions

public enum Permission: String, Codable, CaseIterable, Sendable { case accessibility, screenRecording }

public struct Capabilities: Hashable, Codable, Sendable {
    public var accessibility: Bool
    public var screenRecording: Bool
    public init(accessibility: Bool, screenRecording: Bool) {
        self.accessibility = accessibility; self.screenRecording = screenRecording
    }
}

// MARK: Preflight

public struct PlannedAction: Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case bringForward, hideApps, arrange, minimizeSiblings, cleanDesktop, keepAwake, focusShortcut
    }
    public enum Readiness: Hashable, Sendable {
        case ready
        /// Will be skipped unless this is granted.
        case needs(Permission)
        /// Cannot be done for a reason given in `detail` (e.g. full-screen window).
        case unavailable
    }
    public var id: Kind { kind }
    public var kind: Kind
    /// Imperative and specific: "Hide 4 apps", "Centre Keynote on Built-in Display".
    public var title: String
    public var detail: String
    public var readiness: Readiness
    /// For hideApps: the apps that will be hidden, in display order.
    public var apps: [AppInfo]
    /// For arrange: where each window will go.
    public var targets: [CGWindowID: CGRect]
    public init(kind: Kind, title: String, detail: String, readiness: Readiness = .ready,
                apps: [AppInfo] = [], targets: [CGWindowID: CGRect] = [:]) {
        self.kind = kind; self.title = title; self.detail = detail
        self.readiness = readiness; self.apps = apps; self.targets = targets
    }
}

public struct Finding: Identifiable, Hashable, Sendable {
    public enum Certainty: String, Sendable {
        /// Clearstage looked and it needs attention.
        case confirmedIssue
        /// Clearstage looked and it is fine.
        case confirmedOK
        /// macOS gives Clearstage no way to look. Never word these as a problem or as fine.
        case cannotInspect
    }
    public var id: String
    public var certainty: Certainty
    public var title: String
    public var detail: String
    public var permission: Permission?
    public var settingsURL: URL?
    public init(id: String, certainty: Certainty, title: String, detail: String,
                permission: Permission? = nil, settingsURL: URL? = nil) {
        self.id = id; self.certainty = certainty; self.title = title
        self.detail = detail; self.permission = permission; self.settingsURL = settingsURL
    }
}

public struct PreflightReport: Sendable {
    public var scene: StageScene
    /// Primary window first.
    public var selection: [WindowInfo]
    public var actions: [PlannedAction]
    public var findings: [Finding]
    public init(scene: StageScene, selection: [WindowInfo], actions: [PlannedAction], findings: [Finding]) {
        self.scene = scene; self.selection = selection; self.actions = actions; self.findings = findings
    }
}

// MARK: Reversible record

/// Enough to find a window again, even if its CGWindowID is gone.
public struct WindowRef: Hashable, Codable, Sendable {
    public var windowID: CGWindowID
    public var pid: pid_t
    public var bundleID: String?
    public var appName: String
    public var title: String?
    public init(windowID: CGWindowID, pid: pid_t, bundleID: String?, appName: String, title: String?) {
        self.windowID = windowID; self.pid = pid; self.bundleID = bundleID; self.appName = appName; self.title = title
    }
    public init(_ w: WindowInfo) {
        self.init(windowID: w.id, pid: w.pid, bundleID: w.bundleID, appName: w.appName, title: w.title)
    }
}

public enum StageChange: Hashable, Codable, Sendable {
    case hidApp(AppInfo)
    /// A hidden app was shown because the user switched to one of its windows.
    case showedApp(AppInfo)
    case movedWindow(WindowRef, from: CGRect, to: CGRect)
    case minimizedWindow(WindowRef)
    case coveredDesktop
    case keptAwake
    case ranFocusShortcut(on: String, off: String)
}

public struct JournalEntry: Identifiable, Hashable, Codable, Sendable {
    public enum State: Hashable, Codable, Sendable {
        /// Written to disk BEFORE the change is attempted.
        case intended
        case applied
        case restored
        /// Nothing left to put back, e.g. the app was quit. Plain-language reason.
        case notNeeded(String)
        case failed(String)
    }
    public var id: UUID
    public var change: StageChange
    public var state: State
    public var date: Date
    public init(id: UUID = UUID(), change: StageChange, state: State = .intended, date: Date = Date()) {
        self.id = id; self.change = change; self.state = state; self.date = date
    }
}

public struct StageSession: Identifiable, Codable, Sendable {
    public var id: UUID
    public var scene: StageScene
    public var startedAt: Date
    /// The workspace as it was before anything changed, including z-order and front app.
    public var before: WorkspaceSnapshot
    public var stage: [WindowRef]
    public var entries: [JournalEntry]
    /// The Clearstage process that owns the session; used to detect interruption.
    public var ownerPID: pid_t
    public var bootTime: Date
    public init(id: UUID = UUID(), scene: StageScene, startedAt: Date = Date(), before: WorkspaceSnapshot,
                stage: [WindowRef], entries: [JournalEntry] = [], ownerPID: pid_t, bootTime: Date) {
        self.id = id; self.scene = scene; self.startedAt = startedAt; self.before = before
        self.stage = stage; self.entries = entries; self.ownerPID = ownerPID; self.bootTime = bootTime
    }
}

public struct RestoreReport: Sendable {
    public var entries: [JournalEntry]
    /// True when window stacking order and the front app match the snapshot.
    public var orderRestored: Bool
    public init(entries: [JournalEntry], orderRestored: Bool) {
        self.entries = entries; self.orderRestored = orderRestored
    }
    public var failures: [JournalEntry] { entries.filter { if case .failed = $0.state { true } else { false } } }
    public var isComplete: Bool { failures.isEmpty }
}
