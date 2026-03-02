import CoreGraphics
import Foundation

/// Implemented by the app: the calm backdrop above desktop icons and below windows.
@MainActor public protocol StageSurface: AnyObject {
    func present(tone: BackdropTone, around frames: [CGRect], display: DisplayInfo?)
    func update(around frames: [CGRect])
    func dismiss()
}

public enum StageError: LocalizedError, Equatable {
    case alreadyPrepared
    case interruptedSession
    case notPrepared
    case windowUnavailable
    case windowMinimised
    case journalUnwritable(String)

    public var errorDescription: String? {
        switch self {
        case .alreadyPrepared: "A stage is already set. Restore it first."
        case .interruptedSession: "An earlier session was interrupted. Restore it first."
        case .notPrepared: "No stage is set."
        case .windowUnavailable: "That window is no longer available."
        case .windowMinimised: "That window is minimised. Open it from the Dock first."
        case .journalUnwritable(let reason): "Clearstage could not save its restore record, so nothing was changed. \(reason)"
        }
    }
}

@MainActor
public final class StageEngine {
    private let system: WorkspaceSystem
    private let journal: SessionJournal
    private let surface: StageSurface?
    public private(set) var session: StageSession?
    /// Called after every journal write.
    public var onChange: ((StageSession) -> Void)?

    /// Whether the chosen window was seen in front the last time it was brought forward.
    private(set) var selectionIsInFront = false
    /// A restore ran and could not put everything back; the session is kept so it can be retried.
    private var isLeftover = false
    private var isRecovery = false
    private var pendingRestores = 0
    private var lastReport: RestoreReport?
    /// What the person took out of the plan. Switching windows must not do it either.
    private var declined: Set<PlannedAction.Kind> = []
    private var tail: Task<Void, Never>?

    public convenience init(inspector: WorkspaceInspector, journal: SessionJournal, surface: StageSurface?) {
        self.init(system: LiveSystem(inspector: inspector), journal: journal, surface: surface)
    }

    init(system: WorkspaceSystem, journal: SessionJournal, surface: StageSurface?) {
        self.system = system
        self.journal = journal
        self.surface = surface
    }

    public func prepare(_ report: PreflightReport) async throws -> StageSession {
        try await exclusive { await self.runPrepare(report) }.get()
    }

    public func switchTo(_ window: WindowInfo) async throws {
        try await exclusive { await self.runSwitch(window) }.get()
    }

    public func restore() async -> RestoreReport {
        pendingRestores += 1   // lets a prepare in progress stop early
        return await exclusive {
            self.pendingRestores -= 1
            return await self.runRestore()
        }
    }

    /// Hides an app that turned up after Prepare. It is recorded like any other change, so Restore shows it again.
    public func hide(_ app: AppInfo) async {
        await exclusive {
            guard let session = self.session, !self.isLeftover else { return }
            await self.hide([app], sparing: Set(session.stage.map(\.pid)))
        }
    }

    public func undo(_ entryID: UUID) async {
        await exclusive { await self.runUndo(entryID) }
    }

    public func recover(_ interrupted: StageSession) async -> RestoreReport {
        await exclusive { await self.runRecover(interrupted) }
    }

    /// Every operation awaits macOS, so without this a restore could interleave with a prepare.
    private func exclusive<T: Sendable>(_ work: @escaping @MainActor () async -> T) async -> T {
        let previous = tail
        let task = Task { @MainActor () -> T in
            await previous?.value
            return await work()
        }
        tail = Task { _ = await task.value }
        return await task.value
    }

    // MARK: Prepare

    private func runPrepare(_ report: PreflightReport) async -> Result<StageSession, StageError> {
        if session != nil {
            guard isLeftover else { return .failure(.alreadyPrepared) }
            journal.clear()
            session = nil
        }
        if let stored = journal.storedSession() {
            let running = journal.interruptedSession() == nil && stored.ownerPID != system.ownPID
            if running { return .failure(.alreadyPrepared) }
            if stored.entries.contains(where: Self.isOutstanding) { return .failure(.interruptedSession) }
        }

        let before = system.snapshot()
        let stage = report.selection.map { chosen in
            WindowRef(before.windows.first { $0.id == chosen.id } ?? chosen)
        }
        let new = StageSession(scene: report.scene, before: before, stage: stage,
                               ownerPID: system.ownPID, bootTime: system.bootTime)
        do {
            try journal.write(new)
        } catch {
            return .failure(.journalUnwritable(error.localizedDescription))
        }
        session = new
        isLeftover = false
        isRecovery = false
        lastReport = nil
        selectionIsInFront = false
        onChange?(new)

        // A kind the scene would offer that is missing from the plan was taken out by the person.
        let offered = Preflight.report(scene: report.scene, selection: report.selection, workspace: before,
                                       capabilities: system.capabilities(), battery: nil).actions
        declined = Set(offered.map(\.kind)).subtracting(report.actions.map(\.kind))

        for action in report.actions where action.readiness == .ready {
            guard pendingRestores == 0 else { break }
            switch action.kind {
            case .bringForward: await bringForward(report.selection)
            case .hideApps: await hide(action.apps, sparing: Set(report.selection.map(\.pid)))
            case .minimizeSiblings: await minimiseSiblings(of: report.selection)
            case .arrange: await arrange(report.selection, targets: action.targets)
            case .cleanDesktop: coverDesktop()
            case .keepAwake: keepAwake()
            case .focusShortcut: await runFocusShortcut()
            }
        }
        // Hiding and moving can change what is on top, so check the chosen window again at the end.
        if pendingRestores == 0, report.actions.contains(where: { $0.kind == .bringForward && $0.readiness == .ready }) {
            await bringForward(report.selection)
        }
        return .success(session!)
    }

    private func allowed(_ bundleID: String?) -> Bool {
        guard let prefix = system.onlyBundlePrefix else { return true }
        return bundleID?.hasPrefix(prefix) ?? false
    }

    private func isFront(_ window: WindowInfo) -> Bool {
        system.snapshot().windows.first?.id == window.id
    }

    private func bringForward(_ selection: [WindowInfo]) async {
        let live = selection.filter { allowed($0.bundleID) && system.app(pid: $0.pid)?.bundleID == $0.bundleID }
        guard let primary = live.first else { return }
        for _ in 0..<2 {
            for window in live.reversed() {
                await system.activate(pid: window.pid)
                system.raise(WindowRef(window))
            }
            selectionIsInFront = await waitUntil(0.5) { self.isFront(primary) }
            if selectionIsInFront { break }
        }
    }

    private func hide(_ apps: [AppInfo], sparing selected: Set<pid_t>) async {
        guard let scene = session?.scene else { return }
        var asked: [(id: UUID, app: AppInfo)] = []
        for listed in apps {
            guard pendingRestores == 0 else { break }
            guard let app = system.app(pid: listed.pid), app.bundleID == listed.bundleID, !app.isHidden,
                  allowed(app.bundleID), app.pid != system.ownPID, !selected.contains(app.pid),
                  !(app.bundleID.map { Preflight.meetingBundleIDs.contains($0) || scene.keepBundleIDs.contains($0) } ?? false),
                  let id = intend(.hidApp(app)) else { continue }
            system.hide(pid: app.pid)
            asked.append((id, app))
        }
        // Ask them all first, then wait once: ten apps should not take ten times as long.
        _ = await waitUntil(1.5) { asked.allSatisfy { self.system.app(pid: $0.app.pid)?.isHidden != false } }
        for (id, app) in asked {
            switch system.app(pid: app.pid)?.isHidden {
            case true?: mark(id, .applied)
            case false?: mark(id, .failed("\(app.name) did not hide"))
            case nil: mark(id, .notNeeded("\(app.name) was quit"))
            }
        }
    }

    private func minimiseSiblings(of selection: [WindowInfo]) async {
        let chosen = Set(selection.map(\.id))
        let windows = system.snapshot().windows
        // If the chosen window has gone, its app's other windows are not "other" windows any more.
        let pids = Set(windows.filter { chosen.contains($0.id) }.map(\.pid))
        for window in windows where pids.contains(window.pid) && !chosen.contains(window.id) && allowed(window.bundleID)
            && !Preflight.looksLikeCall(window) {
            guard pendingRestores == 0 else { break }
            let ref = WindowRef(window)
            guard let id = intend(.minimizedWindow(ref)) else { continue }
            system.setMinimized(ref, true)
            let done = await waitUntil(1) { self.system.window(ref)?.isMinimized == true }
            mark(id, done ? .applied : .failed("A \(ref.appName) window did not minimise"))
        }
    }

    private func arrange(_ selection: [WindowInfo], targets: [CGWindowID: CGRect]) async {
        for window in selection {
            guard pendingRestores == 0, let target = targets[window.id], allowed(window.bundleID) else { continue }
            await move(WindowRef(window), to: target, knownFrame: window.frame)
        }
    }

    private func move(_ ref: WindowRef, to target: CGRect, knownFrame: CGRect) async {
        let state = system.window(ref)
        let from = state?.frame ?? knownFrame
        if from.isClose(to: target) { return }
        guard let id = intend(.movedWindow(ref, from: from, to: target)) else { return }
        guard let state else { return mark(id, .failed("Clearstage could not reach the \(ref.appName) window")) }
        guard !state.isFullScreen else { return mark(id, .failed("\(ref.appName) is in full screen")) }
        guard system.capabilities().accessibility else {
            return mark(id, .failed("Needs Accessibility access to move \(ref.appName)"))
        }
        await system.setFrame(ref, to: target)
        _ = await waitUntil(0.3) { self.system.window(ref)?.frame.isClose(to: target) == true }
        guard let actual = system.window(ref)?.frame, !actual.isClose(to: from) else {
            return mark(id, .failed("The \(ref.appName) window did not move"))
        }
        // Apps with a minimum or fixed size settle somewhere else; record where.
        update(id) { $0.change = .movedWindow(ref, from: from, to: actual); $0.state = .applied }
    }

    private func stageFrames() -> [CGRect] {
        guard let session else { return [] }
        return session.stage.compactMap { ref in
            system.window(ref)?.frame ?? session.before.windows.first { $0.id == ref.windowID }?.frame
        }
    }

    private func coverDesktop() {
        guard let surface, let session, let id = intend(.coveredDesktop) else { return }
        let frames = stageFrames()
        let display = frames.first.flatMap { StageGeometry.display(for: $0, in: session.before.displays) }
            ?? session.before.displays.first(where: \.isMain)
        surface.present(tone: session.scene.backdrop, around: frames, display: display)
        mark(id, .applied)
    }

    private func keepAwake() {
        guard let id = intend(.keptAwake) else { return }
        mark(id, system.startKeepAwake() ? .applied : .failed("macOS would not keep the display awake"))
    }

    private func runFocusShortcut() async {
        guard case let .shortcuts(on, off)? = session?.scene.focus, !on.isEmpty, !off.isEmpty,
              let id = intend(.ranFocusShortcut(on: on, off: off)) else { return }
        let ran = await system.runShortcut(on)
        mark(id, ran ? .applied : .failed(Self.didNotRun(on)))
    }

    private static func didNotRun(_ name: String) -> String { "The shortcut “\(name)” did not run" }
    private static let notSaved = "Skipped because the restore record could not be saved"

    // MARK: Switch

    private func runSwitch(_ window: WindowInfo) async -> Result<Void, StageError> {
        guard let current = session, !isLeftover else { return .failure(.notPrepared) }
        let ref = WindowRef(window)
        guard allowed(window.bundleID), window.pid != system.ownPID,
              let app = system.app(pid: window.pid), app.bundleID == window.bundleID,
              system.windowExists(ref) else { return .failure(.windowUnavailable) }

        if app.isHidden {
            guard let id = intend(.showedApp(app)) else { return .failure(.windowUnavailable) }
            system.unhide(pid: app.pid)
            guard await waitUntil(1.5, { self.system.app(pid: app.pid)?.isHidden == false }) else {
                mark(id, .failed("\(app.name) would not show"))
                return .failure(.windowUnavailable)
            }
            mark(id, .applied)
        }

        if system.window(ref)?.isMinimized == true {
            let ours = session!.entries.indices.filter {
                guard case let .minimizedWindow(other) = session!.entries[$0].change else { return false }
                return other.windowID == ref.windowID && Self.isOutstanding(session!.entries[$0])
            }
            // Only undo minimising that we did, or that the window did not have when the session began.
            guard !ours.isEmpty || current.before.windows.contains(where: { $0.id == ref.windowID }) else {
                return .failure(.windowMinimised)
            }
            system.setMinimized(ref, false)
            if await waitUntil(1, { self.system.window(ref)?.isMinimized == false }) {
                finish(ours, .restored)
            }
        }

        let previous = session!.stage
        session!.stage = [ref]
        save()

        let scene = current.scene
        let trusted = system.capabilities().accessibility
        if scene.layout != .keep, !declined.contains(.arrange), trusted, let state = system.window(ref), !state.isFullScreen {
            var shown = window
            shown.frame = state.frame
            if let target = StageGeometry.frames(for: scene.layout, windows: [shown],
                                                 displays: system.snapshot().displays)[window.id] {
                await move(ref, to: target, knownFrame: state.frame)
            }
        }
        await bringForward([window])
        if scene.hideOtherApps, !declined.contains(.hideApps) {
            let leaving = previous.filter { $0.pid != window.pid }.compactMap { system.app(pid: $0.pid) }
            await hide(leaving, sparing: [window.pid])
        }
        if scene.minimizeSiblingWindows, !declined.contains(.minimizeSiblings), trusted {
            await minimiseSiblings(of: [window])
        }
        if session!.entries.contains(where: { $0.change == .coveredDesktop && Self.isOutstanding($0) }) {
            surface?.update(around: stageFrames())
        }
        return .success(())
    }

    // MARK: Undo

    private func runUndo(_ entryID: UUID) async {
        guard let index = session?.entries.firstIndex(where: { $0.id == entryID }),
              Self.isOutstanding(session!.entries[index]) else { return }
        switch session!.entries[index].change {
        case .hidApp(let app): await setVisible(true, app: app, entries: [index])
        case .showedApp(let app): await setVisible(false, app: app, entries: [index])
        case .movedWindow(let ref, let from, _): await putBack(ref, to: from, entries: [index])
        case .minimizedWindow(let ref): await unminimise(ref, entry: index)
        case .coveredDesktop, .keptAwake, .ranFocusShortcut: await reverseSetting(entry: index)
        }
    }

    // MARK: Restore

    private func runRecover(_ interrupted: StageSession) async -> RestoreReport {
        if let session, session.id != interrupted.id, !isLeftover {
            return RestoreReport(entries: interrupted.entries, orderRestored: false)
        }
        var adopted = interrupted
        // "Clearstage was in front" should mean this Clearstage now.
        if adopted.before.frontmostPID == adopted.ownerPID { adopted.before.frontmostPID = system.ownPID }
        adopted.ownerPID = system.ownPID
        session = adopted
        isRecovery = true
        isLeftover = false
        save()
        return await runRestore()
    }

    private static func isOutstanding(_ entry: JournalEntry) -> Bool {
        switch entry.state {
        case .intended, .applied, .failed: true
        case .restored, .notNeeded: false
        }
    }

    private func runRestore() async -> RestoreReport {
        guard let start = session else { return lastReport ?? RestoreReport(entries: [], orderRestored: true) }

        // Newest first. Changes to the same app or window are settled together, straight to the original.
        for index in start.entries.indices.reversed() {
            let entry = session!.entries[index]
            guard Self.isOutstanding(entry) else { continue }
            switch entry.change {
            case .hidApp(let app), .showedApp(let app):
                let same = session!.entries.indices.filter { Self.app(of: session!.entries[$0].change)?.pid == app.pid
                    && Self.app(of: session!.entries[$0].change)?.bundleID == app.bundleID }
                let original = start.before.apps.first { $0.pid == app.pid && $0.bundleID == app.bundleID }
                let firstWasHide = if case .hidApp = session!.entries[same[0]].change { true } else { false }
                let visible = original.map { !$0.isHidden } ?? firstWasHide
                await setVisible(visible, app: app, entries: same.reversed().filter { Self.isOutstanding(session!.entries[$0]) })
            case .movedWindow(let ref, _, _):
                var origin: CGRect?
                var same: [Int] = []
                for i in session!.entries.indices {
                    guard case let .movedWindow(other, from, _) = session!.entries[i].change,
                          other.windowID == ref.windowID, other.pid == ref.pid else { continue }
                    if origin == nil { origin = from }
                    if Self.isOutstanding(session!.entries[i]) { same.append(i) }
                }
                await putBack(ref, to: origin!, entries: same.reversed())
            case .minimizedWindow(let ref):
                await unminimise(ref, entry: index)
            case .coveredDesktop, .keptAwake, .ranFocusShortcut:
                await reverseSetting(entry: index)
            }
        }

        let ordered = await restoreOrder()
        let report = RestoreReport(entries: session!.entries, orderRestored: ordered)
        save()
        lastReport = report
        if report.isComplete {
            journal.clear()
            session = nil
            isLeftover = false
        } else {
            isLeftover = true
        }
        return report
    }

    private static func app(of change: StageChange) -> AppInfo? {
        switch change {
        case .hidApp(let app), .showedApp(let app): app
        default: nil
        }
    }

    /// The process that is that app now. After a crash or reboot it may be a new one.
    private func current(_ app: AppInfo) -> AppInfo? {
        let samePIDs = !isRecovery || Host.isSameBoot(session!.bootTime, system.bootTime)
        if samePIDs, let live = system.app(pid: app.pid), live.bundleID == app.bundleID { return live }
        guard isRecovery, let id = app.bundleID else { return nil }
        return system.apps(bundleID: id).first
    }

    private enum Lookup { case found(WindowRef), gone(String) }

    private func current(_ ref: WindowRef) -> Lookup {
        let sameBoot = !isRecovery || Host.isSameBoot(session!.bootTime, system.bootTime)
        let appAlive = system.app(pid: ref.pid)?.bundleID == ref.bundleID && system.app(pid: ref.pid) != nil
        if sameBoot, appAlive, system.windowExists(ref) { return .found(ref) }
        if isRecovery, let id = ref.bundleID {
            if let title = ref.title, !title.isEmpty, let found = system.findWindow(bundleID: id, title: title) {
                return .found(found)
            }
            if !system.apps(bundleID: id).isEmpty { return .gone("Clearstage could not find that \(ref.appName) window again") }
        }
        return .gone(appAlive ? "That \(ref.appName) window was closed" : "\(ref.appName) was quit")
    }

    private func setVisible(_ visible: Bool, app: AppInfo, entries: [Int]) async {
        guard let newest = entries.first else { return }
        guard allowed(app.bundleID) else { return finish(entries, .failed("Clearstage is limited to other apps right now")) }
        guard let live = current(app) else { return finish(entries, .notNeeded("\(app.name) was quit")) }
        if live.isHidden == !visible {
            let entry = session!.entries[newest]
            let state: JournalEntry.State = switch entry.change {
            case .hidApp where visible:
                .notNeeded(entry.state == .applied ? "You already showed \(app.name)" : "\(app.name) is already showing")
            case .showedApp where !visible: .notNeeded("\(app.name) is already hidden")
            default: .restored
            }
            return finish(entries, state)
        }
        if visible { system.unhide(pid: live.pid) } else { system.hide(pid: live.pid) }
        let done = await waitUntil(1.5) { self.system.app(pid: live.pid)?.isHidden != visible }
        finish(entries, done ? .restored : .failed(visible ? "\(app.name) would not come back" : "\(app.name) did not hide"))
    }

    /// If the window is on another Space, bringing its app forward takes us there.
    private func reach(_ ref: WindowRef) async -> Bool {
        if system.isReachable(ref) { return true }
        await system.activate(pid: ref.pid)
        return await waitUntil(1.5) { self.system.isReachable(ref) }
    }

    private static func elsewhere(_ ref: WindowRef) -> String {
        "The \(ref.appName) window is on another Space. Go to it, then try again."
    }

    private func putBack(_ original: WindowRef, to frame: CGRect, entries: [Int]) async {
        guard let newest = entries.first else { return }
        guard allowed(original.bundleID) else { return finish(entries, .failed("Clearstage is limited to other apps right now")) }
        let ref: WindowRef
        switch current(original) {
        case .gone(let reason): return finish(entries, .notNeeded(reason))
        case .found(let found): ref = found
        }
        guard let state = system.window(ref) else {
            return finish(entries, .failed("Clearstage could not reach the \(ref.appName) window"))
        }
        if state.frame.isClose(to: frame) {
            let moved = session!.entries[newest].state == .applied
            return finish(entries, moved ? .restored : .notNeeded("The \(ref.appName) window is already where it was"))
        }
        guard system.capabilities().accessibility else {
            return finish(entries, .failed("Needs Accessibility access to move \(ref.appName) back"))
        }
        guard await reach(ref) else { return finish(entries, .failed(Self.elsewhere(ref))) }
        guard system.window(ref)?.isFullScreen != true else {
            return finish(entries, .failed("\(ref.appName) is in full screen. Leave full screen and restore again."))
        }
        for _ in 0..<2 {
            await system.setFrame(ref, to: frame)
            if await waitUntil(0.4, { self.system.window(ref)?.frame.isClose(to: frame) == true }) {
                return finish(entries, .restored)
            }
        }
        finish(entries, .failed("The \(ref.appName) window would not go back to its earlier size and place"))
    }

    private func unminimise(_ original: WindowRef, entry: Int) async {
        guard allowed(original.bundleID) else { return finish([entry], .failed("Clearstage is limited to other apps right now")) }
        let ref: WindowRef
        switch current(original) {
        case .gone(let reason): return finish([entry], .notNeeded(reason))
        case .found(let found): ref = found
        }
        if system.capabilities().accessibility {
            guard await reach(ref) else { return finish([entry], .failed(Self.elsewhere(ref))) }
        }
        guard let state = system.window(ref) else {
            return finish([entry], .failed("Clearstage could not reach the \(ref.appName) window"))
        }
        if !state.isMinimized {
            guard system.capabilities().accessibility else {
                return finish([entry], .failed("Needs Accessibility access to bring the \(ref.appName) window back"))
            }
            let applied = session!.entries[entry].state == .applied
            return finish([entry], .notNeeded(applied ? "You already brought the \(ref.appName) window back"
                                                      : "The \(ref.appName) window is not minimised"))
        }
        system.setMinimized(ref, false)
        let done = await waitUntil(1) { self.system.window(ref)?.isMinimized == false }
        finish([entry], done ? .restored : .failed("The \(ref.appName) window would not come back"))
    }

    private func reverseSetting(entry: Int) async {
        switch session!.entries[entry].change {
        case .coveredDesktop:
            if isRecovery { return finish([entry], .notNeeded("The backdrop closed with Clearstage")) }
            surface?.dismiss()
            finish([entry], .restored)
        case .keptAwake:
            if isRecovery { return finish([entry], .notNeeded("Ended when Clearstage closed")) }
            system.stopKeepAwake()
            finish([entry], .restored)
        case .ranFocusShortcut(let on, let off):
            // Running "off" after "on" never ran could end a Focus the user set themselves.
            let state = session!.entries[entry].state
            if state == .failed(Self.didNotRun(on)) || state == .failed(Self.notSaved) {
                return finish([entry], .notNeeded("“\(on)” did not run, so there is nothing to turn off"))
            }
            let ran = await system.runShortcut(off)
            finish([entry], ran ? .restored : .failed(Self.didNotRun(off)))
        default:
            break
        }
    }

    // MARK: Stacking order

    private func restoreOrder() async -> Bool {
        let before = session!.before
        // Front to back, leaving out windows that have since been closed.
        let wanted: [WindowRef] = before.windows.filter { allowed($0.bundleID) }.compactMap {
            if case .found(let ref) = current(WindowRef($0)) { ref } else { nil }
        }
        let ids = wanted.map(\.windowID)
        let wantedSet = Set(ids)

        var front: pid_t?
        if let pid = before.frontmostPID {
            if pid == system.ownPID {
                front = pid
            } else if let app = before.apps.first(where: { $0.pid == pid }), allowed(app.bundleID) {
                front = current(app)?.pid
            }
        }

        func matches() -> Bool {
            let now = system.snapshot()
            // Clearstage's own window is not part of the record, and the app shows it again itself.
            return now.windows.map(\.id).filter(wantedSet.contains) == ids
                && (front == nil || front == system.ownPID || now.frontmostPID == front)
        }

        if front == system.ownPID { await system.activate(pid: system.ownPID) }
        for _ in 0..<2 {
            if matches() { return true }
            let now = system.snapshot()
            let shown = Set(now.windows.map(\.id))
            if now.windows.map(\.id).filter(wantedSet.contains) != ids {
                // Activating a hidden app would show it, so only touch windows that are on screen.
                let backToFront = wanted.reversed().filter { shown.contains($0.windowID) }
                if system.capabilities().accessibility {
                    // Raising alone is usually enough, and spares everyone a parade of activating apps.
                    for ref in backToFront { system.raise(ref) }
                    if let front, front != system.ownPID, system.app(pid: front)?.isHidden == false { await system.activate(pid: front) }
                    if await waitUntil(0.25, matches) { return true }
                    var last: pid_t?
                    for ref in backToFront {
                        if ref.pid != last { await system.activate(pid: ref.pid) }
                        system.raise(ref)
                        last = ref.pid
                    }
                } else {
                    var seen = Set<pid_t>()
                    let apps = wanted.filter { shown.contains($0.windowID) && seen.insert($0.pid).inserted }
                    for ref in apps.reversed() { await system.activate(pid: ref.pid) }
                }
            }
            if let front, front != system.ownPID, system.app(pid: front)?.isHidden == false {
                await system.activate(pid: front)
            }
            if await waitUntil(0.4, matches) { return true }
        }
        return false
    }

    // MARK: Journal

    private func save() {
        guard let session, (try? journal.write(session)) != nil else { return }
        onChange?(session)
    }

    /// Writes the intention before the change. Nil means it could not be saved, so do not make the change.
    private func intend(_ change: StageChange) -> UUID? {
        guard session != nil else { return nil }
        let entry = JournalEntry(change: change)
        session!.entries.append(entry)
        do {
            try journal.write(session!)
        } catch {
            session!.entries[session!.entries.count - 1].state = .failed(Self.notSaved)
            return nil
        }
        onChange?(session!)
        return entry.id
    }

    private func update(_ id: UUID, _ change: (inout JournalEntry) -> Void) {
        guard let index = session?.entries.firstIndex(where: { $0.id == id }) else { return }
        change(&session!.entries[index])
        save()
    }

    private func mark(_ id: UUID, _ state: JournalEntry.State) {
        update(id) { $0.state = state }
    }

    private func finish(_ indices: [Int], _ state: JournalEntry.State) {
        guard !indices.isEmpty else { return }
        for i in indices { session!.entries[i].state = state }
        save()
    }

    private func waitUntil(_ timeout: Double, _ done: () -> Bool) async -> Bool {
        let step = 0.03
        var waited = 0.0
        while !done() {
            if waited >= timeout { return false }
            await system.pause(step)
            waited += step
        }
        return true
    }
}
