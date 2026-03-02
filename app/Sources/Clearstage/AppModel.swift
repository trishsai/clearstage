import AppKit
import ClearstageKit
import Observation
import SwiftUI

@MainActor @Observable
final class AppModel {
    enum Phase: Equatable { case preflight, preparing, live, restoring }
    enum Sheet: Identifiable, Equatable {
        case permission(Permission), editor(StageScene), settings
        var id: String { switch self { case .permission(let p): p.rawValue; case .editor(let s): s.id.uuidString; case .settings: "settings" } }
    }

    // Preflight
    var scenes: [StageScene]
    var sceneID: UUID { didSet { if oldValue != sceneID { sceneChanged() } } }
    private(set) var workspace = WorkspaceSnapshot(windows: [], apps: [], displays: [], frontmostPID: nil)
    private(set) var capabilities = Capabilities(accessibility: false, screenRecording: false)
    private(set) var report: PreflightReport?
    private(set) var selection: [CGWindowID] = []
    private(set) var exempt: Set<String> = []
    private(set) var skipped: Set<PlannedAction.Kind> = []
    private(set) var previews: [CGWindowID: NSImage] = [:]
    var shortcuts: [String]?
    var sheet: Sheet?

    // Live
    private(set) var phase: Phase = .preflight
    private(set) var session: StageSession?
    private(set) var pausedAt: Date?
    private var pausedTotal: TimeInterval = 0
    /// Our own changes are not arrivals.
    private var busy = false
    var covering = false { didSet { onCover?(covering, session) } }
    private(set) var liveMessage: String?
    /// An app that appeared beside the presented window after Prepare.
    private(set) var arrival: AppInfo?
    private var arrivals: Arrivals?
    private var arrivalPoll: Timer?

    // Afterwards
    private(set) var receipt: RestoreReport?
    private(set) var interrupted: StageSession?
    private(set) var notesExposure: CaptureExclusion.Result?
    var errorText: String?

    let inspector = WorkspaceInspector()
    let journal = SessionJournal()
    let store = SceneStore()
    let backdrop = Backdrop()
    private(set) var engine: StageEngine!
    private var poll: Timer?
    private var previewTask: Task<Void, Never>?

    var onPhase: ((Phase, _ old: Phase) -> Void)?
    var onCover: ((Bool, StageSession?) -> Void)?

    init() {
        let loaded = store.load()
        scenes = loaded
        let last = UserDefaults.standard.string(forKey: "lastScene").flatMap(UUID.init(uuidString:))
        sceneID = loaded.first { $0.id == last }?.id ?? loaded[0].id
        engine = StageEngine(inspector: inspector, journal: journal, surface: backdrop)
        engine.onChange = { [weak self] in self?.session = $0 }
        interrupted = journal.interruptedSession()
    }

    var scene: StageScene { scenes.first { $0.id == sceneID } ?? scenes[0] }
    var selectedWindows: [WindowInfo] { selection.compactMap { id in workspace.windows.first { $0.id == id } } }
    var primary: WindowInfo? { selectedWindows.first }
    var display: DisplayInfo? {
        let ds = workspace.displays
        guard let f = primary?.frame else { return ds.first { $0.isMain } ?? ds.first }
        return ds.max { $0.frame.intersection(f).area < $1.frame.intersection(f).area }
    }
    var actions: [PlannedAction] { primary == nil ? [] : report?.actions ?? [] }
    var effectiveActions: [PlannedAction] { actions.filter { !skipped.contains($0.kind) } }
    /// Where each selected window will be after Prepare.
    var targets: [CGWindowID: CGRect] {
        effectiveActions.first { $0.kind == .arrange && $0.readiness == .ready }?.targets ?? [:]
    }
    var willHide: Set<pid_t> {
        Set((effectiveActions.first { $0.kind == .hideApps && $0.readiness == .ready }?.apps ?? []).map(\.pid))
    }

    // MARK: Watching the workspace

    func startWatching() {
        refresh()
        poll?.invalidate()
        poll = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        Task { shortcuts = await FocusShortcuts.available(); rebuild() }
    }
    func stopWatching() { poll?.invalidate(); poll = nil }

    func refresh() {
        guard phase == .preflight else { return }
        workspace = inspector.snapshot()
        capabilities = inspector.capabilities()
        let ids = Set(workspace.windows.map(\.id))
        selection.removeAll { !ids.contains($0) }
        if selection.isEmpty { selection = defaultSelection() }
        rebuild()
        loadPreviews()
    }

    private func defaultSelection() -> [CGWindowID] {
        if let b = scene.preferredBundleID, let w = workspace.windows.first(where: { $0.bundleID == b }) { return [w.id] }
        return workspace.windows.first.map { [$0.id] } ?? []
    }

    func rebuild() {
        let full = Set(selectedWindows.filter { inspector.isFullScreen($0) == true }.map(\.id))
        report = Preflight.report(scene: scene, selection: selectedWindows, workspace: workspace, capabilities: capabilities,
                                  exemptBundleIDs: exempt, fullScreenWindowIDs: full, availableShortcuts: shortcuts.map(Set.init))
    }

    private func loadPreviews() {
        guard capabilities.screenRecording, previewTask == nil else { return }
        let ids = selection + workspace.windows.map(\.id).filter { !selection.contains($0) }.prefix(9)
        previewTask = Task {
            for id in ids {
                if let cg = try? await WindowPreview.image(of: id, maxPixelWidth: selection.contains(id) ? 1100 : 420) {
                    previews[id] = NSImage(cgImage: cg, size: .zero)
                }
            }
            previewTask = nil
        }
    }

    // MARK: Choosing

    func choose(_ w: WindowInfo, adding: Bool = false) {
        clearReceipt(); errorText = nil
        if adding, selection.first != w.id {
            if let i = selection.firstIndex(of: w.id) { selection.remove(at: i) } else { selection = Array(selection.prefix(1)) + [w.id] }
        } else { selection = [w.id] }
        if let b = w.bundleID { exempt.remove(b) }
        rebuild()
    }
    /// A report of something still out of place stays until it is fixed.
    private func clearReceipt() { if receipt?.isComplete != false { receipt = nil } }
    func toggleKeep(_ app: AppInfo) {
        guard let b = app.bundleID else { return }
        if exempt.contains(b) { exempt.remove(b) } else { exempt.insert(b) }
        rebuild()
    }
    func toggleSkip(_ k: PlannedAction.Kind) {
        if skipped.contains(k) { skipped.remove(k) } else { skipped.insert(k) }
    }
    private func sceneChanged() {
        UserDefaults.standard.set(sceneID.uuidString, forKey: "lastScene")
        skipped = []; exempt = []; clearReceipt()
        if let b = scene.preferredBundleID, primary?.bundleID != b, let w = workspace.windows.first(where: { $0.bundleID == b }) { selection = [w.id] }
        rebuild()
    }

    // MARK: Scenes

    func save(_ s: StageScene) {
        if let i = scenes.firstIndex(where: { $0.id == s.id }) { scenes[i] = s } else { scenes.append(s) }
        persist(); sceneID = s.id; rebuild()
    }
    func delete(_ s: StageScene) {
        guard !s.isBuiltIn else { return }
        scenes.removeAll { $0.id == s.id }; persist()
        if sceneID == s.id { sceneID = scenes[0].id }
    }
    func updateNotes(_ text: String) {
        guard let i = scenes.firstIndex(where: { $0.id == (session?.scene.id ?? sceneID) }) else { return }
        scenes[i].notes = text; persist()
    }
    private func persist() {
        do { try store.save(scenes) } catch { errorText = "Your scenes could not be saved: \(error.localizedDescription)" }
    }

    // MARK: Prepare, live, restore

    func prepare() async {
        guard phase == .preflight, interrupted == nil else { return }
        refresh()
        // An unfinished restore gets one more try before a new record replaces it.
        if engine.session != nil { _ = await engine.restore(); refresh() }
        guard var r = report, !r.selection.isEmpty else { errorText = "Choose a window to present first."; return }
        r.actions = effectiveActions
        receipt = nil; errorText = nil; pausedAt = nil; pausedTotal = 0; covering = false; liveMessage = nil
        if let i = scenes.firstIndex(where: { $0.id == sceneID }), let b = r.selection[0].bundleID, scenes[i].preferredBundleID != b, !scenes[i].isBuiltIn {
            scenes[i].preferredBundleID = b; persist()
        }
        move(to: .preparing)
        do {
            session = try await engine.prepare(r)
            let missed = session?.entries.filter { if case .failed = $0.state { true } else { false } }.count ?? 0
            if missed > 0 { liveMessage = missed == 1 ? "1 change did not take. Pause to see it." : "\(missed) changes did not take. Pause to see them." }
            // macOS can refuse to bring another app forward, and there is no error when it does.
            if liveMessage == nil, let front = inspector.snapshot().windows.first, front.pid != r.selection[0].pid {
                liveMessage = "Click \(r.selection[0].appName) to bring it forward"
            }
            move(to: .live)
            settle()
            arrivalPoll = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.lookForArrivals() } }
        } catch {
            _ = await engine.restore()
            errorText = "Prepare stopped and everything was put back. \(error.localizedDescription)"
            move(to: .preflight)
        }
    }

    func restore() async {
        guard phase == .live else { return }
        covering = false; pausedAt = nil
        arrivalPoll?.invalidate(); arrivalPoll = nil; arrival = nil; arrivals = nil
        move(to: .restoring)
        receipt = await engine.restore()
        session = nil; selection = []
        move(to: .preflight)
        refresh()
    }

    /// The engine keeps an incomplete session, so what failed can be tried again.
    func retryRestore() async {
        guard phase == .preflight, engine.session != nil else { return }
        receipt = await engine.restore(); refresh()
    }

    // MARK: Apps that turn up mid-scene

    private func settle() { arrivals = Arrivals(settled: inspector.snapshot()); arrival = nil }
    private func lookForArrivals() {
        guard phase == .live, !busy, let s = session else { return }
        let found = arrivals?.newcomer(in: inspector.snapshot(), session: s)
        if found?.pid != arrival?.pid { arrival = found }
    }
    func hideArrival() async {
        guard let a = arrival else { return }
        busy = true; defer { busy = false }
        arrival = nil
        await engine.hide(a); session = engine.session
        if inspector.snapshot().windows.contains(where: { $0.pid == a.pid }) { liveMessage = "\(a.name) did not hide" }
    }
    func keepArrival() { if let a = arrival { arrivals?.ignore(a.pid); arrival = nil } }

    func switchTo(_ w: WindowInfo) async {
        busy = true; defer { busy = false; settle() }
        do { try await engine.switchTo(w); session = engine.session; liveMessage = nil }
        catch { liveMessage = "Could not switch. \(error.localizedDescription)" }
    }
    /// Everything the presenter could switch to, including windows of apps Clearstage hid.
    func switchable() -> [WindowInfo] {
        let now = inspector.snapshot().windows
        let before = (session?.before.windows ?? []).filter { b in !now.contains { $0.id == b.id } }
        let running = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
        return (now + before).filter { running.contains($0.pid) }
    }
    func undo(_ e: JournalEntry) async {
        busy = true; defer { busy = false; settle() }
        await engine.undo(e.id); session = engine.session
    }

    func togglePause() {
        if let p = pausedAt { pausedTotal += Date().timeIntervalSince(p); pausedAt = nil; covering = false } else { pausedAt = Date() }
    }
    func elapsed(at now: Date) -> TimeInterval {
        guard let s = session else { return 0 }
        return max(0, (pausedAt ?? now).timeIntervalSince(s.startedAt) - pausedTotal)
    }

    // MARK: Interrupted sessions

    func recover() async {
        guard let s = interrupted else { return }
        interrupted = nil; move(to: .restoring)
        receipt = await engine.recover(s)
        move(to: .preflight); refresh()
    }
    func dismissInterrupted() { journal.clear(); interrupted = nil; refresh() }

    func checkNotesExposure() async { notesExposure = await CaptureExclusion.probe() }

    private func move(to p: Phase) { let old = phase; phase = p; onPhase?(p, old) }
}

extension CGRect { var area: CGFloat { isNull ? 0 : width * height } }

extension StageChange {
    var summary: String {
        switch self {
        case .hidApp(let a): "Hid \(a.name)"
        case .showedApp(let a): "Showed \(a.name)"
        case .movedWindow(let w, _, _): "Moved \(w.title ?? w.appName)"
        case .minimizedWindow(let w): "Minimised \(w.title ?? w.appName)"
        case .coveredDesktop: "Covered the desktop"
        case .keptAwake: "Kept the display awake"
        case .ranFocusShortcut(let on, _): "Ran the shortcut \(on)"
        }
    }
    var symbol: String {
        switch self {
        case .hidApp: "eye.slash"
        case .showedApp: "eye"
        case .movedWindow: "rectangle.center.inset.filled"
        case .minimizedWindow: "minus.rectangle"
        case .coveredDesktop: "menubar.dock.rectangle"
        case .keptAwake: "sun.max"
        case .ranFocusShortcut: "moon"
        }
    }
}

extension RestoreReport {
    /// One honest sentence about what came back.
    var summary: String {
        if !isComplete { return failures.count == 1 ? "1 thing could not be put back" : "\(failures.count) things could not be put back" }
        let back = entries.filter { $0.state == .restored }
        let (apps, windows) = returned
        var parts: [String] = []
        if apps > 0 { parts.append(apps == 1 ? "1 app" : "\(apps) apps") }
        if windows > 0 { parts.append(windows == 1 ? "1 window" : "\(windows) windows") }
        if back.contains(where: { $0.change == .coveredDesktop }) { parts.append("the desktop") }
        let line = parts.isEmpty ? "Your workspace is back" : "Back in place: " + parts.formatted(.list(type: .and))
        return orderRestored ? line : line + ". Some windows may be stacked in a different order"
    }
}
