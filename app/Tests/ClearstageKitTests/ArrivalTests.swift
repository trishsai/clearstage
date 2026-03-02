import XCTest
@testable import ClearstageKit

@MainActor
final class ArrivalTests: XCTestCase {
    var system: FakeSystem!
    var engine: StageEngine!
    var journal: SessionJournal!

    override func setUp() async throws {
        system = .standard()
        journal = SessionJournal(directory: temporaryDirectory())
        engine = StageEngine(system: system, journal: journal, surface: FakeSurface())
        let now = system.snapshot()
        let deck = now.windows.first { $0.title == "Deck" }!
        _ = try await engine.prepare(Preflight.report(scene: StageScene(name: "Test", symbol: "star"), selection: [deck],
                                                      workspace: now, capabilities: system.capabilities(), battery: nil))
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: journal.directory) }

    func testNothingNewIsReportedAfterPrepare() {
        var a = Arrivals(settled: system.snapshot())
        XCTAssertNil(a.newcomer(in: system.snapshot(), session: engine.session!))
    }

    func testAHiddenAppThatComesBackIsNoticedAndCanBeHiddenAgain() async {
        var a = Arrivals(settled: system.snapshot())
        system.unhide(pid: system.app(named: "Mail").pid)
        let found = a.newcomer(in: system.snapshot(), session: engine.session!)
        XCTAssertEqual(found?.name, "Mail")
        await engine.hide(found!)
        XCTAssertTrue(system.app(named: "Mail").hidden)
        XCTAssertNil(a.newcomer(in: system.snapshot(), session: engine.session!))
        let report = await engine.restore()
        XCTAssertTrue(report.isComplete)
        XCTAssertFalse(system.app(named: "Mail").hidden)
        XCTAssertEqual(report.entries.filter { if case .hidApp(let x) = $0.change { x.name == "Mail" } else { false } }.count, 2)
        XCTAssertEqual(report.returned.apps, 2, "Mail was hidden twice but is one app")
    }

    func testKeepSilencesItUntilItLeavesAndReturns() {
        var a = Arrivals(settled: system.snapshot())
        let mail = system.app(named: "Mail").pid
        system.unhide(pid: mail); a.ignore(mail)
        XCTAssertNil(a.newcomer(in: system.snapshot(), session: engine.session!))
        system.hide(pid: mail); _ = a.newcomer(in: system.snapshot(), session: engine.session!)
        system.unhide(pid: mail)
        XCTAssertEqual(a.newcomer(in: system.snapshot(), session: engine.session!)?.name, "Mail")
    }
}
