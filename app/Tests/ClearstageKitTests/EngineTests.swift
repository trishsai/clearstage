import CoreGraphics
import XCTest
@testable import ClearstageKit

@MainActor
final class EngineTests: XCTestCase {
    var system: FakeSystem!
    var surface: FakeSurface!
    var journal: SessionJournal!
    var engine: StageEngine!

    override func setUp() async throws {
        system = .standard()
        surface = FakeSurface()
        journal = SessionJournal(directory: temporaryDirectory())
        engine = StageEngine(system: system, journal: journal, surface: surface)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: journal.directory)
    }

    func scene(_ change: (inout StageScene) -> Void = { _ in }) -> StageScene {
        var s = StageScene(name: "Test", symbol: "star")
        change(&s)
        return s
    }

    func report(_ titles: [String] = ["Deck"], scene: StageScene? = nil) -> PreflightReport {
        let workspace = system.snapshot()
        let selection = titles.map { title in workspace.windows.first { $0.title == title }! }
        return Preflight.report(scene: scene ?? self.scene(), selection: selection, workspace: workspace,
                                capabilities: system.capabilities(), battery: nil)
    }

    func states(_ entries: [JournalEntry]) -> [JournalEntry.State] { entries.map(\.state) }

    func entry(_ entries: [JournalEntry], _ match: (StageChange) -> Bool) -> JournalEntry? {
        entries.first { match($0.change) }
    }

    func testPrepareTidiesAndVerifies() async throws {
        let session = try await engine.prepare(report())
        XCTAssertTrue(session.entries.allSatisfy { $0.state == .applied }, "\(session.entries)")
        XCTAssertTrue(system.app(named: "Mail").hidden)
        XCTAssertTrue(system.app(named: "Notes").hidden)
        XCTAssertFalse(system.app(named: "Zoom").hidden, "meeting apps are left alone")
        XCTAssertFalse(system.app(named: "Keynote").hidden)
        XCTAssertTrue(system.window(titled: "Draft").minimised)
        let area = system.displays[0].visibleFrame
        XCTAssertEqual(system.window(titled: "Deck").frame.width, (area.width * 0.82).rounded())
        XCTAssertEqual(system.snapshot().windows.first?.title, "Deck")
        XCTAssertTrue(engine.selectionIsInFront)
        XCTAssertTrue(surface.isShown)
        XCTAssertEqual(surface.frames, [system.window(titled: "Deck").frame])
        XCTAssertTrue(system.awake)
        XCTAssertEqual(journal.storedSession()?.entries, session.entries)
    }

    func testEveryChangeIsOnDiskAsIntendedBeforeItHappens() async throws {
        var checked: [String] = []
        let journal = journal!
        func intended(_ what: String) {
            let entries = journal.storedSession()?.entries ?? []
            XCTAssertEqual(entries.last?.state, .intended, "no intent on disk before: \(what)")
            checked.append(what)
        }
        system.willChange = { what in if !what.hasPrefix("activate") { intended(what) } }
        surface.willPresent = { intended("backdrop") }
        _ = try await engine.prepare(report(scene: scene { $0.focus = .shortcuts(on: "On", off: "Off") }))
        XCTAssertEqual(checked, ["hide Mail", "hide Notes", "minimise Draft", "move Deck", "backdrop",
                                 "awake on", "shortcut On"])
    }

    func testRestorePutsEverythingBack() async throws {
        let original = system.picture
        _ = try await engine.prepare(report(scene: scene { $0.focus = .shortcuts(on: "On", off: "Off") }))
        let result = await engine.restore()
        XCTAssertEqual(system.picture, original, "apps, frames and stacking order")
        XCTAssertEqual(system.frontPID, 102, "the original front app")
        XCTAssertTrue(result.orderRestored)
        XCTAssertTrue(result.isComplete)
        XCTAssertTrue(result.entries.allSatisfy { $0.state == .restored }, "\(result.entries)")
        XCTAssertFalse(surface.isShown)
        XCTAssertFalse(system.awake)
        XCTAssertTrue(system.log.contains("shortcut Off"))
        XCTAssertNil(engine.session)
        XCTAssertNil(journal.storedSession())
        XCTAssertTrue(FileManager.default.fileExists(atPath: journal.archiveURL.path))
    }

    func testRestoreTwiceAndAtOnceIsHarmless() async throws {
        let original = system.picture
        _ = try await engine.prepare(report())
        async let first = engine.restore()
        async let second = engine.restore()
        let (a, b) = await (first, second)
        XCTAssertEqual(a.entries, b.entries)
        let count = system.log.count
        let third = await engine.restore()
        XCTAssertEqual(third.entries, a.entries)
        XCTAssertEqual(system.log.count, count, "nothing is touched again")
        XCTAssertEqual(system.picture, original)
    }

    func testRestoreDuringPrepareStopsFurtherChanges() async throws {
        system.editApp("Notes") { $0.refusesHide = true }   // makes prepare wait, so the restore gets in
        let original = system.picture
        let plan = report()
        let engine = engine!
        var restoring: Task<RestoreReport, Never>?
        system.willChange = { what in
            if what == "hide Notes" { restoring = Task { await engine.restore() } }
        }
        _ = try await engine.prepare(plan)
        let result = await restoring!.value
        XCTAssertFalse(system.log.contains { $0.hasPrefix("minimise") || $0 == "awake on" }, "\(system.log)")
        XCTAssertTrue(result.isComplete)
        XCTAssertEqual(system.picture, original)
        XCTAssertNil(engine.session)
    }

    func testAShortcutSkippedForLackOfARecordIsNotReversed() async throws {
        var plan = report(scene: scene { $0.focus = .shortcuts(on: "On", off: "Off") })
        plan.actions.removeAll { $0.kind != .keepAwake && $0.kind != .focusShortcut }
        let directory = journal.directory
        system.willChange = { what in
            // The disk stops taking writes between keeping awake and the shortcut.
            if what == "awake on" { try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path) }
        }
        let session = try await engine.prepare(plan)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        XCTAssertEqual(session.entries.last?.state, .failed("Skipped because the restore record could not be saved"))
        _ = await engine.restore()
        XCTAssertFalse(system.log.contains { $0.hasPrefix("shortcut") }, "\(system.log)")
    }

    func testAnAppQuitDuringTheSessionNeedsNothing() async throws {
        _ = try await engine.prepare(report())
        system.quit("Mail")
        let result = await engine.restore()
        let mail = entry(result.entries) { if case .hidApp(let a) = $0 { a.name == "Mail" } else { false } }
        XCTAssertEqual(mail?.state, .notNeeded("Mail was quit"))
        XCTAssertFalse(system.app(named: "Notes").hidden)
        XCTAssertTrue(result.isComplete)
    }

    func testAReusedPIDIsNotTheSameApp() async throws {
        _ = try await engine.prepare(report())
        system.quit("Mail")
        system.apps.append(.init(pid: 102, bundleID: "com.example.other", name: "Other", hidden: true))
        _ = await engine.restore()
        XCTAssertTrue(system.app(named: "Other").hidden)
        XCTAssertFalse(system.log.contains("unhide Other"))
    }

    func testAnAppTheUserAlreadyShowedIsNotNeeded() async throws {
        _ = try await engine.prepare(report())
        system.editApp("Mail") { $0.hidden = false }
        let result = await engine.restore()
        let mail = entry(result.entries) { if case .hidApp(let a) = $0 { a.name == "Mail" } else { false } }
        XCTAssertEqual(mail?.state, .notNeeded("You already showed Mail"))
    }

    func testARefusedHideFailsWithoutStoppingTheRest() async throws {
        system.editApp("Mail") { $0.refusesHide = true }
        let session = try await engine.prepare(report())
        let mail = entry(session.entries) { if case .hidApp(let a) = $0 { a.name == "Mail" } else { false } }
        XCTAssertEqual(mail?.state, .failed("Mail did not hide"))
        XCTAssertTrue(system.app(named: "Notes").hidden)
        XCTAssertTrue(system.awake)
        let result = await engine.restore()
        XCTAssertTrue(result.isComplete, "nothing to put back is not a failure")
    }

    func testAWindowThatRefusesItsSizeIsRecordedWhereItLanded() async throws {
        system.edit("Deck") { $0.refusesSize = true }
        let before = system.window(titled: "Deck").frame
        let session = try await engine.prepare(report())
        guard case let .movedWindow(_, from, to)? = entry(session.entries, {
            if case .movedWindow = $0 { true } else { false }
        })?.change else { return XCTFail("no move recorded") }
        XCTAssertEqual(from, before)
        XCTAssertEqual(to, system.window(titled: "Deck").frame)
        XCTAssertEqual(to.size, before.size)
        _ = await engine.restore()
        XCTAssertEqual(system.window(titled: "Deck").frame, before)
    }

    func testAWindowThatWillNotMoveFails() async throws {
        system.edit("Deck") { $0.refusesMove = true }
        let session = try await engine.prepare(report())
        let move = entry(session.entries) { if case .movedWindow = $0 { true } else { false } }
        XCTAssertEqual(move?.state, .failed("The Keynote window did not move"))
        let result = await engine.restore()
        XCTAssertTrue(result.isComplete)
    }

    func testAWindowHoldingTheCallIsNotMinimised() async throws {
        let i = system.windows.firstIndex { $0.title == "Draft" }!
        system.windows[i].title = "Meet - abc-defg-hij"
        let session = try await engine.prepare(report())
        XCTAssertFalse(system.windows[i].minimised)
        XCTAssertNil(entry(session.entries) { if case .minimizedWindow = $0 { true } else { false } })
    }

    func testRestoreGoesToTheSpaceAWindowIsOn() async throws {
        let before = system.snapshot().windows
        _ = try await engine.prepare(report())
        for i in system.windows.indices { system.windows[i].onAnotherSpace = true }
        let result = await engine.restore()
        XCTAssertTrue(result.isComplete, "\(result.failures)")
        XCTAssertEqual(system.snapshot().windows, before)
    }

    func testAWindowLeftOnAnotherSpaceIsReportedAndCanBeRetried() async throws {
        _ = try await engine.prepare(report())
        system.activationChangesSpace = false
        for i in system.windows.indices { system.windows[i].onAnotherSpace = true }
        let first = await engine.restore()
        XCTAssertEqual(first.failures.count, 2, "the moved window and the minimised one")
        for f in first.failures {
            guard case .failed(let why) = f.state else { return XCTFail() }
            XCTAssertTrue(why.contains("another Space"), why)
        }
        for i in system.windows.indices { system.windows[i].onAnotherSpace = false }
        let second = await engine.restore()
        XCTAssertTrue(second.isComplete)
    }

    func testAMovedWindowGoesBackEvenIfMovedSince() async throws {
        let before = system.window(titled: "Deck").frame
        _ = try await engine.prepare(report())
        system.edit("Deck") { $0.frame = CGRect(x: 5, y: 50, width: 300, height: 200) }
        _ = await engine.restore()
        XCTAssertEqual(system.window(titled: "Deck").frame, before)
    }

    func testAFailedRestoreKeepsTheRecordAndCanBeRetried() async throws {
        let original = system.picture
        _ = try await engine.prepare(report())
        system.editApp("Mail") { $0.refusesUnhide = true }
        let first = await engine.restore()
        XCTAssertFalse(first.isComplete)
        XCTAssertFalse(first.orderRestored)
        XCTAssertNotNil(engine.session)
        XCTAssertNotNil(journal.storedSession())
        system.editApp("Mail") { $0.refusesUnhide = false }
        let second = await engine.restore()
        XCTAssertTrue(second.isComplete)
        XCTAssertNil(engine.session)
        XCTAssertEqual(system.picture, original)
    }

    func testAPrepareAfterAFailedRestoreStartsAgain() async throws {
        _ = try await engine.prepare(report())
        system.editApp("Mail") { $0.refusesUnhide = true }
        _ = await engine.restore()
        let next = try await engine.prepare(report(scene: scene { $0.layout = .keep }))
        XCTAssertEqual(engine.session?.id, next.id)
    }

    func testPrepareRefusesWhileLiveOrInterrupted() async throws {
        let plan = report()
        _ = try await engine.prepare(plan)
        do { _ = try await engine.prepare(plan); XCTFail("prepared twice") }
        catch { XCTAssertEqual(error as? StageError, .alreadyPrepared) }

        var dead = journal.storedSession()!
        dead.ownerPID = 999_999
        try journal.write(dead)
        let fresh = StageEngine(system: system, journal: journal, surface: nil)
        do { _ = try await fresh.prepare(plan); XCTFail("overwrote an interrupted session") }
        catch { XCTAssertEqual(error as? StageError, .interruptedSession) }
    }

    func testNothingChangesWhenTheRecordCannotBeSaved() async throws {
        let file = temporaryDirectory().appendingPathComponent("not-a-folder")
        try Data().write(to: file)
        let engine = StageEngine(system: system, journal: SessionJournal(directory: file), surface: surface)
        do { _ = try await engine.prepare(report()); XCTFail("prepared without a record") }
        catch {}
        XCTAssertEqual(system.log, [])
    }

    func testOnlyReadyActionsRun() async throws {
        system.trusted = false
        let session = try await engine.prepare(report())
        XCTAssertFalse(system.window(titled: "Draft").minimised)
        XCTAssertFalse(session.entries.contains { if case .movedWindow = $0.change { true } else { false } })
        XCTAssertTrue(system.app(named: "Mail").hidden)
    }

    func testThePrefixLimitsEverythingEvenIfAPlanSaysOtherwise() async throws {
        system.apps.append(.init(pid: 201, bundleID: "app.clearstage.fixture.a", name: "Fixture A"))
        system.apps.append(.init(pid: 202, bundleID: "app.clearstage.fixture.b", name: "Fixture B"))
        system.windows.append(.init(id: 21, pid: 201, title: "A1", frame: CGRect(x: 0, y: 40, width: 400, height: 300)))
        system.windows.append(.init(id: 22, pid: 202, title: "B1", frame: CGRect(x: 50, y: 90, width: 400, height: 300)))
        let unlimited = report(["Deck"])   // planned as if nothing were limited
        system.onlyBundlePrefix = "app.clearstage.fixture"
        let realBefore = system.picture.filter { !$0.hasPrefix("Fixture B") }
        _ = try await engine.prepare(unlimited)
        XCTAssertTrue(system.app(named: "Fixture B").hidden)
        XCTAssertFalse(system.log.contains { $0.contains("Mail") || $0.contains("Notes") || $0.contains("Deck")
            || $0.contains("Draft") || $0.contains("Keynote") }, "\(system.log)")
        _ = await engine.restore()
        XCTAssertEqual(system.picture.filter { !$0.hasPrefix("Fixture B") }, realBefore)
    }

    func testAMeetingAppIsNotHiddenEvenIfListed() async throws {
        var plan = report()
        let index = plan.actions.firstIndex { $0.kind == .hideApps }!
        plan.actions[index].apps.append(AppInfo(pid: 104, bundleID: "us.zoom.xos", name: "Zoom", isHidden: false))
        _ = try await engine.prepare(plan)
        XCTAssertFalse(system.app(named: "Zoom").hidden)
    }

    func testSwitchingShowsAHiddenAppAndTidiesTheOneLeft() async throws {
        let original = system.picture
        let inbox = system.snapshot().windows.first { $0.title == "Inbox" }!
        _ = try await engine.prepare(report())
        try await engine.switchTo(inbox)
        XCTAssertFalse(system.app(named: "Mail").hidden)
        XCTAssertTrue(system.app(named: "Keynote").hidden)
        XCTAssertEqual(system.snapshot().windows.first?.title, "Inbox")
        XCTAssertEqual(engine.session?.stage.map(\.title), ["Inbox"])
        XCTAssertEqual(surface.frames, [system.window(titled: "Inbox").frame])
        XCTAssertTrue(engine.session!.entries.contains { if case .showedApp = $0.change { true } else { false } })

        let flips = system.log.count
        let result = await engine.restore()
        XCTAssertTrue(result.isComplete, "\(result.failures)")
        XCTAssertEqual(system.picture, original)
        XCTAssertFalse(system.log.dropFirst(flips).contains("hide Mail"), "no hide then show on the way back")
    }

    func testSwitchingLeavesAloneWhatWasTakenOutOfThePlan() async throws {
        let inbox = system.snapshot().windows.first { $0.title == "Inbox" }!
        var plan = report()
        plan.actions.removeAll { [.hideApps, .arrange, .minimizeSiblings].contains($0.kind) }
        _ = try await engine.prepare(plan)
        try await engine.switchTo(inbox)
        XCTAssertFalse(system.app(named: "Keynote").hidden)
        XCTAssertFalse(system.log.contains { $0.hasPrefix("move") || $0.hasPrefix("minimise") || $0.hasPrefix("hide") },
                       "\(system.log)")
    }

    func testSwitchingThereAndBackRestoresCleanly() async throws {
        let original = system.picture
        let windows = system.snapshot().windows
        _ = try await engine.prepare(report())
        for title in ["Inbox", "Deck", "Private notes", "Draft"] {
            try await engine.switchTo(windows.first { $0.title == title }!)
            XCTAssertEqual(system.snapshot().windows.first?.title, title)
        }
        let result = await engine.restore()
        XCTAssertTrue(result.isComplete, "\(result.failures)")
        XCTAssertTrue(result.orderRestored)
        XCTAssertEqual(system.picture, original)
    }

    func testAnAppThatWasAlreadyHiddenIsHiddenAgain() async throws {
        let library = WindowInfo(id: 6, pid: 105, bundleID: "com.apple.Music", appName: "Music",
                                 title: "Library", frame: system.window(titled: "Library").frame)
        let original = system.picture
        _ = try await engine.prepare(report())
        try await engine.switchTo(library)
        XCTAssertFalse(system.app(named: "Music").hidden)
        _ = await engine.restore()
        XCTAssertTrue(system.app(named: "Music").hidden)
        XCTAssertEqual(system.picture.filter { $0.contains("hidden=") }, original.filter { $0.contains("hidden=") })
    }

    func testSwitchingWithoutAStageThrows() async {
        do { try await engine.switchTo(system.snapshot().windows[0]); XCTFail("switched") }
        catch { XCTAssertEqual(error as? StageError, .notPrepared) }
    }

    func testUndoPutsOneChangeBack() async throws {
        let session = try await engine.prepare(report())
        let mail = entry(session.entries) { if case .hidApp(let a) = $0 { a.name == "Mail" } else { false } }!
        await engine.undo(mail.id)
        XCTAssertFalse(system.app(named: "Mail").hidden)
        XCTAssertTrue(system.app(named: "Notes").hidden)
        let cover = entry(session.entries) { $0 == .coveredDesktop }!
        await engine.undo(cover.id)
        XCTAssertFalse(surface.isShown)
        XCTAssertTrue(system.awake)
        XCTAssertEqual(engine.session?.entries.filter { $0.state == .restored }.count, 2)
        system.editApp("Mail") { $0.hidden = true }   // the person hides it again; it is theirs now
        _ = await engine.restore()
        XCTAssertTrue(system.app(named: "Mail").hidden)
    }

    func testAShortcutThatDidNotRunIsNotReversed() async throws {
        system.shortcutResults["On"] = false
        _ = try await engine.prepare(report(scene: scene { $0.focus = .shortcuts(on: "On", off: "Off") }))
        let result = await engine.restore()
        XCTAssertFalse(system.log.contains("shortcut Off"))
        XCTAssertTrue(result.isComplete)
    }

    // MARK: Recovery

    /// Prepares, then pretends Clearstage died and a new one started.
    func interrupt(scene: StageScene? = nil) async throws -> (StageEngine, StageSession) {
        _ = try await engine.prepare(report(scene: scene))
        var dead = journal.storedSession()!
        dead.ownerPID = 999_999
        try journal.write(dead)
        return (StageEngine(system: system, journal: journal, surface: nil), journal.interruptedSession()!)
    }

    func testRecoverAfterACrash() async throws {
        let original = system.picture
        let (next, session) = try await interrupt(scene: scene { $0.focus = .shortcuts(on: "On", off: "Off") })
        system.log = []
        let result = await next.recover(session)
        XCTAssertTrue(result.isComplete, "\(result.failures)")
        XCTAssertEqual(system.picture, original)
        XCTAssertTrue(result.orderRestored)
        XCTAssertTrue(system.log.contains("shortcut Off"))
        XCTAssertFalse(system.log.contains("awake off"), "it ended with the old process")
        let gone = result.entries.filter { if case .notNeeded = $0.state { true } else { false } }.map(\.change)
        XCTAssertEqual(gone, [.coveredDesktop, .keptAwake])
        XCTAssertNil(journal.storedSession())
    }

    func testRecoverAfterARestartFindsAppsAndWindowsAgain() async throws {
        let frame = system.window(titled: "Deck").frame
        var (next, session) = try await interrupt()
        session.bootTime = session.bootTime.addingTimeInterval(-3600)
        // New process ids and window ids, as after a restart. Keynote reopened where Clearstage left it.
        for i in system.apps.indices { system.apps[i].pid += 1000 }
        for i in system.windows.indices { system.windows[i].id += 1000; system.windows[i].pid += 1000 }
        system.quit("Notes")
        let result = await next.recover(session)
        XCTAssertEqual(system.window(titled: "Deck").frame, frame)
        XCTAssertFalse(system.window(titled: "Draft").minimised)
        XCTAssertFalse(system.app(named: "Mail").hidden)
        let notes = entry(result.entries) { if case .hidApp(let a) = $0 { a.name == "Notes" } else { false } }
        XCTAssertEqual(notes?.state, .notNeeded("Notes was quit"))
        XCTAssertTrue(result.isComplete, "\(result.failures)")
    }

    func testRecoverSaysSoWhenAWindowCannotBeFound() async throws {
        var (next, session) = try await interrupt()
        session.bootTime = session.bootTime.addingTimeInterval(-3600)
        system.edit("Deck") { $0.title = "Something else"; $0.id = 77 }
        let result = await next.recover(session)
        let move = entry(result.entries) { if case .movedWindow = $0 { true } else { false } }
        XCTAssertEqual(move?.state, .notNeeded("Clearstage could not find that Keynote window again"))
    }

    func testRecoverFromACrashBetweenIntentAndResult() async throws {
        let mail = AppInfo(pid: 102, bundleID: "com.apple.mail", name: "Mail", isHidden: false)
        let notes = AppInfo(pid: 103, bundleID: "com.apple.Notes", name: "Notes", isHidden: false)
        let session = StageSession(scene: scene(), before: system.snapshot(), stage: [],
                                   entries: [JournalEntry(change: .hidApp(mail)), JournalEntry(change: .hidApp(notes))],
                                   ownerPID: 999_999, bootTime: Host.bootTime)
        system.editApp("Mail") { $0.hidden = true }   // hidden just before the crash; Notes never was
        try journal.write(session)
        let result = await engine.recover(journal.interruptedSession()!)
        XCTAssertFalse(system.app(named: "Mail").hidden)
        XCTAssertEqual(states(result.entries), [.restored, .notNeeded("Notes is already showing")])
        XCTAssertNil(journal.storedSession())
    }
}
