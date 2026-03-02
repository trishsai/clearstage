import CoreGraphics
import XCTest
@testable import ClearstageKit

final class JournalTests: XCTestCase {
    var directory: URL!
    var journal: SessionJournal!

    override func setUp() {
        directory = temporaryDirectory()
        journal = SessionJournal(directory: directory)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    func session(owner: pid_t = 999_999, boot: Date = Host.bootTime) -> StageSession {
        let app = AppInfo(pid: 5, bundleID: "a.b", name: "B", isHidden: false)
        let ref = WindowRef(windowID: 3, pid: 5, bundleID: "a.b", appName: "B", title: "T")
        return StageSession(
            scene: StageScene.defaults[0],
            before: WorkspaceSnapshot(windows: [], apps: [app], displays: [], frontmostPID: 5),
            stage: [ref],
            entries: [JournalEntry(change: .hidApp(app), state: .applied),
                      JournalEntry(change: .movedWindow(ref, from: .zero, to: CGRect(x: 1, y: 2, width: 3, height: 4)),
                                   state: .failed("no")),
                      JournalEntry(change: .ranFocusShortcut(on: "a", off: "b"), state: .notNeeded("x"))],
            ownerPID: owner, bootTime: boot)
    }

    func testRoundTripAndArchive() throws {
        let written = session()
        try journal.write(written)
        let read = try XCTUnwrap(journal.interruptedSession())
        XCTAssertEqual(read.entries, written.entries)
        XCTAssertEqual(read.bootTime, written.bootTime)
        journal.clear()
        XCTAssertNil(journal.interruptedSession())
        XCTAssertTrue(FileManager.default.fileExists(atPath: journal.archiveURL.path))
        journal.clear()   // nothing there is fine
    }

    func testARunningOwnerIsNotInterrupted() throws {
        try journal.write(session(owner: getpid()))
        XCTAssertNil(journal.interruptedSession())
    }

    func testARestartOrAReusedPIDIsInterrupted() throws {
        try journal.write(session(owner: getpid(), boot: Host.bootTime.addingTimeInterval(-86_400)))
        XCTAssertNotNil(journal.interruptedSession())
        try journal.write(session(owner: getpid()))
        // The file was last written before this process existed, so it was not us.
        try FileManager.default.setAttributes([.modificationDate: Host.processStart(getpid())!.addingTimeInterval(-60)],
                                              ofItemAtPath: journal.sessionURL.path)
        XCTAssertNotNil(journal.interruptedSession())
    }

    func testACorruptFileIsMovedAsideAndDoesNotBlock() throws {
        try Data("{ not json".utf8).write(to: journal.sessionURL)
        XCTAssertNil(journal.interruptedSession())
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertFalse(names.contains("session.json"))
        XCTAssertTrue(names.contains { $0.hasPrefix("session-corrupt-") && $0.hasSuffix(".json") }, "\(names)")
        try journal.write(session())
        XCTAssertNotNil(journal.interruptedSession())
    }

    func testGuardianReopensOnceAndOnlyForItsOwner() throws {
        XCTAssertFalse(Guardian.shouldReopen(after: 999_999, journal: journal), "clean end")
        try journal.write(session(owner: 999_999))
        XCTAssertFalse(Guardian.shouldReopen(after: 123, journal: journal))
        XCTAssertTrue(Guardian.shouldReopen(after: 999_999, journal: journal))
        XCTAssertFalse(Guardian.shouldReopen(after: 999_999, journal: journal), "no reopen loop")
    }

    func testSceneStoreRoundTrip() throws {
        let store = SceneStore(directory: directory)
        XCTAssertEqual(store.load(), StageScene.defaults)
        var scenes = StageScene.defaults
        scenes[0].notes = "hello"
        scenes[0].focus = .shortcuts(on: "a", off: "b")
        scenes.append(StageScene(name: "Mine", symbol: "star", targetMinutes: 5))
        try store.save(scenes)
        XCTAssertEqual(SceneStore(directory: directory).load(), scenes)
    }

    func testScenesFromAnotherVersionAreKept() throws {
        let json = """
        {"version": 9, "extra": true, "scenes": [
          {"id": "00000000-0000-4000-8000-00000000000A", "name": "Old", "symbol": "star"},
          {"name": "New", "symbol": "bolt", "layout": "holographic", "backdrop": "ink", "sparkle": 3,
           "focus": {"telepathy": {}}},
          {"garbage": true}
        ]}
        """
        try Data(json.utf8).write(to: directory.appendingPathComponent("scenes.json"))
        let scenes = SceneStore(directory: directory).load()
        XCTAssertEqual(scenes.map(\.name), ["Old", "New"])
        XCTAssertEqual(scenes[0].id.uuidString, "00000000-0000-4000-8000-00000000000A")
        XCTAssertTrue(scenes[0].hideOtherApps)
        XCTAssertEqual(scenes[1].layout, .centered)
        XCTAssertEqual(scenes[1].backdrop, .ink)
        XCTAssertEqual(scenes[1].focus, .guide)
    }

    func testAnUnreadableSceneFileFallsBackAndIsKept() throws {
        try Data("nope".utf8).write(to: directory.appendingPathComponent("scenes.json"))
        XCTAssertEqual(SceneStore(directory: directory).load(), StageScene.defaults)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("scenes-corrupt-") })
    }
}

@MainActor
final class HelperTests: XCTestCase {
    func testToolArgumentsAreNotGivenToAShell() async {
        let result = await FocusShortcuts.execute("/bin/echo", ["run", "Do $(whoami); rm -rf x"], timeout: 5)
        XCTAssertEqual(result?.status, 0)
        XCTAssertEqual(result?.output, "run Do $(whoami); rm -rf x\n")
    }

    func testAToolThatHangsIsStopped() async {
        let started = Date()
        let result = await FocusShortcuts.execute("/bin/sleep", ["30"], timeout: 0.3)
        XCTAssertNil(result)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testCaptureVerdict() {
        func image(left: CGColor, right: CGColor) -> CGImage {
            let context = CGContext(data: nil, width: 88, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(left)
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            context.setFillColor(right)
            context.fill(CGRect(x: 48, y: 0, width: 40, height: 40))
            return context.makeImage()!
        }
        let green = CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        let magenta = CGColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
        let grey = CGColor(srgbRed: 0.4, green: 0.4, blue: 0.4, alpha: 1)
        XCTAssertEqual(CaptureExclusion.verdict(for: image(left: green, right: magenta)), .visible)
        XCTAssertEqual(CaptureExclusion.verdict(for: image(left: green, right: grey)), .excluded)
        guard case .unknown = CaptureExclusion.verdict(for: image(left: grey, right: grey)) else {
            return XCTFail("a capture without the control says nothing")
        }
    }
}
