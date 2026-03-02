import AppKit
import XCTest
@testable import ClearstageKit

/// Real processes, real hiding. Only throwaway apps built here are ever acted on: the engine is
/// limited to their bundle prefix. Run with CLEARSTAGE_LIVE_TESTS=1.
///
/// Nothing is activated and fixture windows sit behind everything else, so the person at the Mac
/// keeps their focus.
@MainActor
final class LiveTests: XCTestCase {
    static let prefix = "app.clearstage.fixture.kittest"

    var folder: URL!

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CLEARSTAGE_LIVE_TESTS"] == "1",
                          "set CLEARSTAGE_LIVE_TESTS=1 to run")
        let root = ProcessInfo.processInfo.environment["CLEARSTAGE_LIVE_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        folder = root.appendingPathComponent("clearstage-live-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        guard let folder else { return }
        for app in NSWorkspace.shared.runningApplications where app.bundleIdentifier?.hasPrefix(Self.prefix) == true {
            app.forceTerminate()
        }
        for line in processes(containing: folder.lastPathComponent) {
            if let pid = pid_t(line.split(separator: " ").first ?? "") { kill(pid, SIGKILL) }
        }
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Building and launching

    func run(_ path: String, _ arguments: [String], environment: [String: String] = [:]) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        try process.run()
        return process
    }

    func processes(containing text: String) -> [String] {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid=,command="]
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.contains(text) }
    }

    func bundle(_ name: String, sources: [URL], background: Bool = false) throws -> URL {
        let app = folder.appendingPathComponent("\(name).app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        var info: [String: Any] = ["CFBundleIdentifier": "\(Self.prefix).\(name)", "CFBundleExecutable": name,
                                   "CFBundleName": name, "CFBundlePackageType": "APPL"]
        if background { info["LSBackgroundOnly"] = true }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        let compiler = try run("/usr/bin/xcrun", ["swiftc", "-swift-version", "5", "-o",
                                                  macOS.appendingPathComponent(name).path] + sources.map(\.path))
        compiler.waitUntilExit()
        XCTAssertEqual(compiler.terminationStatus, 0, "fixture \(name) did not compile")
        return app
    }

    /// A regular app with one small window, ordered behind everything.
    func windowedApp(_ name: String) throws -> URL {
        let source = folder.appendingPathComponent("\(name)-main.swift")
        try """
        import AppKit
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 260, height: 160),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Clearstage test \(name)"
        window.orderBack(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) { exit(0) }
        app.run()
        """.write(to: source, atomically: true, encoding: .utf8)
        return try bundle(name, sources: [source])
    }

    func launch(_ app: URL) async throws -> pid_t {
        try run("/usr/bin/open", ["-g", "-n", app.path]).waitUntilExit()
        let id = "\(Self.prefix).\(app.deletingPathExtension().lastPathComponent)"
        let inspector = WorkspaceInspector(onlyBundlePrefix: Self.prefix)
        var found: pid_t?
        let ready = await eventually {
            found = inspector.snapshot().windows.first { $0.bundleID == id }?.pid
            return found != nil
        }
        XCTAssertTrue(ready, "\(id) showed no window")
        return try XCTUnwrap(found)
    }

    func eventually(_ timeout: Double = 8, _ condition: @escaping () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { return false }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return true
    }

    func isHidden(_ pid: pid_t) -> Bool { NSRunningApplication(processIdentifier: pid)?.isHidden == true }

    // MARK: Tests

    func testHideSwitchAndRestoreRoundTrip() async throws {
        let a = try await launch(windowedApp("alpha"))
        let b = try await launch(windowedApp("beta"))

        let system = QuietSystem(WorkspaceInspector(onlyBundlePrefix: Self.prefix))
        let journal = SessionJournal(directory: folder.appendingPathComponent("data"))
        let engine = StageEngine(system: system, journal: journal, surface: nil)

        let workspace = system.snapshot()
        XCTAssertEqual(Set(workspace.apps.map(\.pid)), [a, b], "nothing outside the prefix is in view")
        let alpha = try XCTUnwrap(workspace.windows.first { $0.pid == a })
        let beta = try XCTUnwrap(workspace.windows.first { $0.pid == b })
        var scene = StageScene(name: "Live", symbol: "star", layout: .keep, cleanDesktop: false, focus: .leave)
        scene.minimizeSiblingWindows = false
        var report = Preflight.report(scene: scene, selection: [alpha], workspace: workspace,
                                      capabilities: system.capabilities(), battery: nil)
        report.actions.removeAll { $0.kind == .bringForward }

        let session = try await engine.prepare(report)
        XCTAssertTrue(isHidden(b))
        XCTAssertFalse(isHidden(a))
        print("LIVE after prepare: entries \(session.entries.map { "\($0.change.label) \($0.state)" })")
        XCTAssertTrue(system.windowExists(WindowRef(beta)), "a hidden window still exists")
        XCTAssertEqual(system.window(WindowRef(beta))?.frame, beta.frame)

        try await engine.switchTo(beta)
        XCTAssertFalse(isHidden(b))
        let aHidden = await eventually(2) { self.isHidden(a) }
        XCTAssertTrue(aHidden, "the app left behind is hidden")

        let result = await engine.restore()
        print("LIVE restore: \(result.entries.map { "\($0.change.label) \($0.state)" }), order restored: \(result.orderRestored)")
        XCTAssertTrue(result.isComplete, "\(result.failures)")
        XCTAssertFalse(isHidden(a))
        XCTAssertFalse(isHidden(b))
        XCTAssertNil(journal.storedSession())
    }

    func testGuardianReopensAfterAKillAndStaysQuietAfterACleanEnd() async throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/ClearstageKit").standardized
        let kit = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && !$0.lastPathComponent.hasPrefix(".") }
        let main = folder.appendingPathComponent("main.swift")
        try Self.ownerProgram.write(to: main, atomically: true, encoding: .utf8)
        let owner = try bundle("owner", sources: kit + [main], background: true)
        let executable = owner.appendingPathComponent("Contents/MacOS/owner").path
        let victim = try await launch(windowedApp("victim"))

        let data = folder.appendingPathComponent("data")
        let environment = ["CLEARSTAGE_DATA_DIR": data.path, "CLEARSTAGE_ONLY_BUNDLE_PREFIX": Self.prefix]
        func text(_ name: String) -> String? { try? String(contentsOf: data.appendingPathComponent(name), encoding: .utf8) }
        func guardians() -> [String] { processes(containing: Guardian.flag).filter { $0.contains(folder.lastPathComponent) } }

        // Clean end: the helper must leave without reopening anything.
        let clean = try run(executable, ["--clean"], environment: environment)
        clean.waitUntilExit()
        XCTAssertEqual(clean.terminationStatus, 0, text("log.txt") ?? "")
        let cleanGone = await eventually(5) { guardians().isEmpty }
        XCTAssertTrue(cleanGone, "helper lingered: \(guardians())")
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertNil(text("recovered.txt"))
        print("LIVE clean end: helper gone, nothing reopened")

        // Killed while the stage is set.
        let killed = try run(executable, ["--own"], environment: environment)
        let ready = await eventually { text("ready.txt") != nil }
        XCTAssertTrue(ready, text("log.txt") ?? "no log")
        XCTAssertTrue(isHidden(victim), text("log.txt") ?? "")
        XCTAssertEqual(guardians().count, 1)
        let started = Date()
        kill(killed.processIdentifier, SIGKILL)
        let recovered = await eventually(15) { text("recovered.txt") != nil }
        XCTAssertTrue(recovered, "not reopened. \(text("log.txt") ?? "")")
        let shown = await eventually(3) { !self.isHidden(victim) }
        XCTAssertTrue(shown)
        print("LIVE after SIGKILL: reopened and recovered in \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
        print("LIVE recovered process: \(text("recovered.txt") ?? "nothing")")
        let gone = await eventually(5) { self.processes(containing: self.folder.lastPathComponent + "/owner.app").isEmpty }
        XCTAssertTrue(gone, "\(processes(containing: folder.lastPathComponent + "/owner.app"))")
        XCTAssertFalse(FileManager.default.fileExists(atPath: data.appendingPathComponent("session.json").path))
    }

    /// A stand-in for the app, built from the real engine sources.
    private static let ownerProgram = """
    import AppKit

    Guardian.runIfRequested(CommandLine.arguments)
    let data = SessionJournal.defaultDirectory
    try? FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
    func note(_ name: String, _ text: String) {
        try? text.write(to: data.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    Task { @MainActor in
        let inspector = WorkspaceInspector()
        guard inspector.onlyBundlePrefix?.hasPrefix("app.clearstage.fixture") == true else { exit(3) }
        let journal = SessionJournal()
        let engine = StageEngine(inspector: inspector, journal: journal, surface: nil)

        if CommandLine.arguments.contains("--recover") {
            guard let interrupted = journal.interruptedSession() else { note("log.txt", "nothing interrupted"); exit(4) }
            let report = await engine.recover(interrupted)
            note("recovered.txt", "prefix \\(inspector.onlyBundlePrefix ?? "none"), "
                + report.entries.map { "\\($0.state)" }.joined(separator: " ")
                + ", complete \\(report.isComplete), order restored \\(report.orderRestored)")
            exit(0)
        }

        // Nothing on stage: hide every fixture app, which is only the victim.
        var actions = Preflight.report(scene: StageScene(name: "Live", symbol: "star", layout: .keep,
                                                         cleanDesktop: false, focus: .leave),
                                       selection: [], workspace: inspector.snapshot(),
                                       capabilities: inspector.capabilities(), battery: nil)
        var found = false
        for _ in 0..<100 where !found {
            actions = Preflight.report(scene: actions.scene, selection: [], workspace: inspector.snapshot(),
                                       capabilities: inspector.capabilities(), battery: nil)
            found = actions.actions.contains { $0.kind == .hideApps }
            if !found { try? await Task.sleep(nanoseconds: 50_000_000) }
        }
        Guardian.start(watching: getpid(), appURL: Bundle.main.bundleURL)
        Guardian.start(watching: getpid(), appURL: Bundle.main.bundleURL)   // a second call adds nothing
        do {
            let session = try await engine.prepare(actions)
            note("log.txt", session.entries.map { "\\($0.state)" }.joined(separator: " "))
        } catch {
            note("log.txt", "\\(error)")
            exit(5)
        }
        if CommandLine.arguments.contains("--clean") {
            let report = await engine.restore()
            exit(report.isComplete ? 0 : 6)
        }
        note("ready.txt", "ready")
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 90) { exit(9) }
    RunLoop.main.run()
    """
}

private extension StageChange {
    var label: String {
        switch self {
        case .hidApp(let a): "hid \(a.name)"
        case .showedApp(let a): "showed \(a.name)"
        case .movedWindow(let r, _, _): "moved \(r.appName)"
        case .minimizedWindow(let r): "minimised \(r.appName)"
        case .coveredDesktop: "covered desktop"
        case .keptAwake: "kept awake"
        case .ranFocusShortcut: "ran shortcut"
        }
    }
}

/// The live system, except that it never takes focus away from whatever the person is doing.
@MainActor
final class QuietSystem: WorkspaceSystem {
    let live: LiveSystem
    init(_ inspector: WorkspaceInspector) { live = LiveSystem(inspector: inspector) }
    var onlyBundlePrefix: String? { live.onlyBundlePrefix }
    var ownPID: pid_t { live.ownPID }
    var bootTime: Date { live.bootTime }
    func capabilities() -> Capabilities { live.capabilities() }
    func snapshot() -> WorkspaceSnapshot { live.snapshot() }
    func app(pid: pid_t) -> AppInfo? { live.app(pid: pid) }
    func apps(bundleID: String) -> [AppInfo] { live.apps(bundleID: bundleID) }
    func hide(pid: pid_t) { live.hide(pid: pid) }
    func unhide(pid: pid_t) { live.unhide(pid: pid) }
    func activate(pid: pid_t) async {}
    func isReachable(_ ref: WindowRef) -> Bool { live.isReachable(ref) }
    func windowExists(_ ref: WindowRef) -> Bool { live.windowExists(ref) }
    func window(_ ref: WindowRef) -> WindowState? { live.window(ref) }
    func findWindow(bundleID: String, title: String) -> WindowRef? { live.findWindow(bundleID: bundleID, title: title) }
    func setFrame(_ ref: WindowRef, to frame: CGRect) async { await live.setFrame(ref, to: frame) }
    func setMinimized(_ ref: WindowRef, _ minimised: Bool) { live.setMinimized(ref, minimised) }
    func raise(_ ref: WindowRef) { live.raise(ref) }
    func startKeepAwake() -> Bool { live.startKeepAwake() }
    func stopKeepAwake() { live.stopKeepAwake() }
    func runShortcut(_ name: String) async -> Bool { false }
    func pause(_ seconds: Double) async { await live.pause(seconds) }
}
