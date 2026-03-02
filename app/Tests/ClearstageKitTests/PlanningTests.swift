import CoreGraphics
import XCTest
@testable import ClearstageKit

@MainActor
final class PreflightTests: XCTestCase {
    var system: FakeSystem!

    override func setUp() async throws {
        system = .standard()
    }

    func report(_ scene: StageScene = StageScene(name: "T", symbol: "star"), titles: [String] = ["Deck"],
                exempt: Set<String> = [], fullScreen: Set<CGWindowID> = [], shortcuts: Set<String>? = nil,
                battery: BatteryState? = nil) -> PreflightReport {
        let workspace = system.snapshot()
        return Preflight.report(scene: scene,
                                selection: titles.map { t in workspace.windows.first { $0.title == t }! },
                                workspace: workspace, capabilities: system.capabilities(), exemptBundleIDs: exempt,
                                fullScreenWindowIDs: fullScreen, availableShortcuts: shortcuts, battery: battery)
    }

    func action(_ report: PreflightReport, _ kind: PlannedAction.Kind) -> PlannedAction? {
        report.actions.first { $0.kind == kind }
    }

    func testActionsAreInOrderWithPlainTitles() {
        var scene = StageScene(name: "T", symbol: "star")
        scene.focus = .shortcuts(on: "On", off: "Off")
        let r = report(scene)
        XCTAssertEqual(r.actions.map(\.kind), [.bringForward, .hideApps, .minimizeSiblings, .arrange,
                                               .cleanDesktop, .keepAwake, .focusShortcut])
        XCTAssertEqual(r.actions.map(\.title), [
            "Bring Keynote to the front", "Hide 2 apps", "Minimise 1 other Keynote window",
            "Centre Keynote on Built-in Display", "Cover the desktop", "Keep the Mac awake",
            "Run your shortcut “On”",
        ])
        XCTAssertTrue(r.actions.allSatisfy { $0.readiness == .ready })
    }

    func testWhatASceneHasOffIsLeftOut() {
        let scene = StageScene(name: "T", symbol: "star", layout: .keep, hideOtherApps: false,
                               minimizeSiblingWindows: false, cleanDesktop: false, keepAwake: false, focus: .leave)
        XCTAssertEqual(report(scene).actions.map(\.kind), [.bringForward])
    }

    func testNothingToDoIsLeftOut() {
        system.quit("Mail"); system.quit("Notes"); system.quit("Music")
        system.windows.removeAll { $0.title == "Draft" }
        XCTAssertNil(action(report(), .hideApps))
        XCTAssertNil(action(report(), .minimizeSiblings))
        let frame = action(report(), .arrange)!.targets[1]!
        system.edit("Deck") { $0.frame = frame }
        XCTAssertNil(action(report(), .arrange))
    }

    func testHiding() {
        system.apps.append(.init(pid: 110, bundleID: "com.apple.finder", name: "Finder"))
        system.apps.append(.init(pid: 111, bundleID: "com.example.quiet", name: "Quiet"))
        let hide = action(report(), .hideApps)!
        XCTAssertEqual(hide.apps.map(\.name), ["Mail", "Notes", "Quiet"], "on screen first, no idle Finder, no Zoom")
        XCTAssertEqual(hide.title, "Hide 2 apps")
        XCTAssertEqual(hide.detail, "Mail and Notes. Also 1 app with no window on screen. Zoom is left alone.")

        system.windows.append(.init(id: 9, pid: 110, title: "Downloads", frame: CGRect(x: 0, y: 40, width: 400, height: 300)))
        XCTAssertTrue(action(report(), .hideApps)!.apps.contains { $0.name == "Finder" })

        let kept = StageScene(name: "T", symbol: "star", keepBundleIDs: ["com.apple.mail"])
        XCTAssertFalse(action(report(kept), .hideApps)!.apps.contains { $0.name == "Mail" })
        XCTAssertFalse(action(report(exempt: ["com.apple.Notes"]), .hideApps)!.apps.contains { $0.name == "Notes" })
    }

    func testReadinessFollowsPermission() {
        system.trusted = false
        let r = report()
        XCTAssertEqual(action(r, .arrange)?.readiness, .needs(.accessibility))
        XCTAssertEqual(action(r, .minimizeSiblings)?.readiness, .needs(.accessibility))
        XCTAssertEqual(action(r, .hideApps)?.readiness, .ready)
        XCTAssertEqual(action(r, .bringForward)?.readiness, .ready)
        let siblings = r.findings.first { $0.id == "siblings" }
        XCTAssertEqual(siblings?.certainty, .confirmedIssue)
        XCTAssertEqual(siblings?.permission, .accessibility)
    }

    func testFullScreenCannotBeArranged() {
        let r = report(fullScreen: [1])
        XCTAssertEqual(action(r, .arrange)?.readiness, .unavailable)
        XCTAssertEqual(action(r, .arrange)?.targets, [:])
        XCTAssertTrue(r.findings.contains { $0.id == "fullscreen-1" && $0.certainty == .confirmedIssue })
    }

    func testAWindowThatHasGone() {
        let workspace = system.snapshot()
        let deck = workspace.windows.first { $0.title == "Deck" }!
        system.windows.removeAll { $0.title == "Deck" }
        let r = Preflight.report(scene: StageScene(name: "T", symbol: "star"), selection: [deck],
                                 workspace: system.snapshot(), capabilities: system.capabilities(), battery: nil)
        XCTAssertTrue(r.findings.contains { $0.id == "window-gone-1" && $0.certainty == .confirmedIssue })
        XCTAssertNil(action(r, .bringForward))
        XCTAssertNil(action(r, .arrange))
        XCTAssertNil(action(r, .minimizeSiblings))
    }

    func testFindings() {
        system.displays.append(DisplayInfo(id: 2, name: "Studio Display", frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
                                           visibleFrame: CGRect(x: 1512, y: 25, width: 2560, height: 1415), isMain: false))
        var scene = StageScene(name: "T", symbol: "star")
        scene.focus = .shortcuts(on: "On", off: "Gone")
        let r = report(scene, shortcuts: ["On"], battery: BatteryState(percent: 12, onBattery: true))
        func finding(_ id: String) -> Finding? { r.findings.first { $0.id == id } }
        XCTAssertEqual(finding("displays")?.detail,
                       "Built-in Display and Studio Display. The stage is on Built-in Display. Check which one you share.")
        XCTAssertEqual(finding("shortcut-missing-Gone")?.certainty, .confirmedIssue)
        XCTAssertEqual(action(r, .focusShortcut)?.readiness, .unavailable)
        XCTAssertEqual(finding("battery")?.title, "Battery is at 12%")
        XCTAssertEqual(finding("window-ready-1")?.certainty, .confirmedOK)
        XCTAssertEqual(finding("meeting-104")?.certainty, .confirmedOK)
        XCTAssertEqual(finding("focus-state")?.certainty, .cannotInspect)
        XCTAssertNotNil(finding("focus-state")?.settingsURL)
        XCTAssertEqual(finding("broadcast")?.certainty, .cannotInspect)
        XCTAssertNil(report(battery: BatteryState(percent: 12, onBattery: false)).findings.first { $0.id == "battery" })

        let copy = r.actions.flatMap { [$0.title, $0.detail] } + r.findings.flatMap { [$0.title, $0.detail] }
        for text in copy {
            XCTAssertFalse(text.contains("!") || text.contains("—") || text.contains("AX"), text)
        }
    }
}

final class GeometryTests: XCTestCase {
    let display = DisplayInfo(id: 1, name: "Main", frame: CGRect(x: 0, y: 0, width: 1600, height: 1000),
                              visibleFrame: CGRect(x: 0, y: 25, width: 1600, height: 900), isMain: true)
    let second = DisplayInfo(id: 2, name: "Side", frame: CGRect(x: 1600, y: 0, width: 1000, height: 1600),
                             visibleFrame: CGRect(x: 1600, y: 25, width: 1000, height: 1575), isMain: false)

    func window(_ id: CGWindowID, x: CGFloat = 10) -> WindowInfo {
        WindowInfo(id: id, pid: 1, bundleID: nil, appName: "A", title: nil, frame: CGRect(x: x, y: 40, width: 300, height: 200))
    }

    func frames(_ layout: StageLayout, _ windows: [WindowInfo]) -> [CGWindowID: CGRect] {
        StageGeometry.frames(for: layout, windows: windows, displays: [display, second])
    }

    func testLayouts() {
        XCTAssertEqual(frames(.keep, [window(1)])[1], window(1).frame)
        XCTAssertEqual(frames(.fill, [window(1)])[1], display.visibleFrame)
        XCTAssertEqual(frames(.centered, [window(1)])[1], CGRect(x: 144, y: 106, width: 1312, height: 738))
        XCTAssertEqual(frames(.widescreen, [window(1)])[1], CGRect(x: 0, y: 25, width: 1600, height: 900))
        XCTAssertEqual(frames(.centered, [window(1), window(2)]).count, 1)
        XCTAssertEqual(frames(.sideBySide, [window(1)]), frames(.centered, [window(1)]))
        XCTAssertEqual(frames(.sideBySide, [window(1), window(2)]),
                       [1: CGRect(x: 0, y: 25, width: 796, height: 900), 2: CGRect(x: 804, y: 25, width: 796, height: 900)])
    }

    func testThePrimaryWindowPicksTheDisplay() {
        let target = frames(.widescreen, [window(1, x: 1900)])[1]!
        XCTAssertTrue(second.visibleFrame.contains(target))
        XCTAssertEqual(target.width / target.height, 16.0 / 9.0, accuracy: 0.0001)
        XCTAssertTrue(display.visibleFrame.contains(frames(.fill, [window(1, x: 9000)])[1]!), "off screen uses the main one")
        XCTAssertEqual(StageGeometry.frames(for: .fill, windows: [], displays: [display]), [:])
    }
}
