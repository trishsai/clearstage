#if LAB
// Development only. Compiled into `build-app.sh lab`, never into a release.
//   --lab snapshots <dir>   draw our own windows to PNG (needs no permission)
//   --lab verify <dir>      Prepare, switch, restore; compare the workspace before and after
//   --lab tour <dir>        the same, driven by real clicks and recorded to tour.mov
//   --lab crash <dir>       Prepare, then SIGKILL ourselves while live
import AppKit
import ApplicationServices
import AVFoundation
import ClearstageKit
import ScreenCaptureKit
import SwiftUI

@MainActor enum Lab {
    static func runIfRequested(_ d: AppDelegate) {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--lab"), a.count > i + 2 else { return }
        let dir = URL(fileURLWithPath: a[i + 2])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task {
            try? await Task.sleep(for: .seconds(2))
            do {
                switch a[i + 1] {
                case "snapshots": try await snapshots(d, dir)
                case "verify": try await verify(d, dir)
                case "tour": try await tour(d, dir)
                case "crash": save(d.model.inspector.snapshot(), dir, "before.json"); await d.model.prepare(); await wait(1); save(d.model.inspector.snapshot(), dir, "live.json"); note(dir, "crash.txt", "live, pid \(getpid()), entries \(d.model.session?.entries.count ?? 0)"); kill(getpid(), SIGKILL)
                case "recover":
                    drawAll(dir, "interrupted"); await d.model.recover(); await wait(1); drawAll(dir, "recovered")
                    save(d.model.receipt?.entries ?? [], dir, "recovered.json"); save(d.model.inspector.snapshot(), dir, "recovered-workspace.json")
                case "permissions":
                    Permissions.request(.accessibility); await wait(1); Permissions.request(.screenRecording)
                    for _ in 0 ..< 1200 where !(Permissions.status(.accessibility) && Permissions.status(.screenRecording)) { await wait(1) }
                    note(dir, "permissions.txt", "accessibility \(Permissions.status(.accessibility)) screenRecording \(Permissions.status(.screenRecording))")
                default: break
                }
            } catch { note(dir, "error.txt", "\(error)") }
            NSApp.terminate(nil)
        }
    }
    static func note(_ dir: URL, _ name: String, _ text: String) { try? text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8) }
    static func save<T: Encodable>(_ v: T, _ dir: URL, _ name: String) {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601
        try? e.encode(v).write(to: dir.appendingPathComponent(name))
    }
    static func draw(_ w: NSWindow, _ url: URL) {
        guard let v = w.contentView?.superview ?? w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: url)
    }
    static func drawAll(_ dir: URL, _ prefix: String) {
        for (n, w) in NSApp.windows.filter({ $0.isVisible && $0.level.rawValue >= 0 && $0.frame.width > 100 }).enumerated() { draw(w, dir.appendingPathComponent("\(prefix)-\(n).png")) }
    }
    static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

    static func snapshots(_ d: AppDelegate, _ dir: URL) async throws {
        let m = d.model
        drawAll(dir, "main")
        for s in m.scenes.dropFirst() { m.sceneID = s.id; await wait(1); drawAll(dir, "scene-\(s.name)") }
        m.sheet = .editor(m.scenes[1]); await wait(1); drawAll(dir, "editor")
        m.sheet = nil; await wait(0.6); m.sheet = .permission(.accessibility); await wait(1); drawAll(dir, "permission")
        m.sheet = nil; await wait(0.6); m.sheet = .settings; await wait(1); drawAll(dir, "settings"); m.sheet = nil; await wait(0.6)
        m.sceneID = m.scenes[1].id
        await m.prepare(); await wait(1); drawAll(dir, "live")
        m.togglePause(); await wait(0.8); drawAll(dir, "review"); m.togglePause()
        await m.restore(); await wait(1.2); drawAll(dir, "restored")
    }

    struct Verdict: Codable {
        var accessibility, screenRecording: Bool
        var entries: [JournalEntry]
        var reportComplete, orderRestored: Bool
        var framesMatch, hiddenStateMatches, stackingMatches, frontAppMatches: Bool
        var notesProbe: String
        var prepareSeconds, restoreSeconds: Double
    }
    /// The stand-ins may be on another Space than the one in front.
    static func gather(_ m: AppModel) async {
        for _ in 0 ..< 3 where m.inspector.snapshot().windows.count < 5 {
            NSApp.activate()
            for k in ["roadmap", "chat"] { NSRunningApplication.runningApplications(withBundleIdentifier: "app.clearstage.fixture.\(k)").first?.activate(); await wait(1) }
        }
        m.refresh()
    }
    static func verify(_ d: AppDelegate, _ dir: URL) async throws {
        let m = d.model, ins = m.inspector
        await gather(m)
        if let w = m.workspace.windows.first(where: { $0.bundleID?.hasSuffix("roadmap") == true }) { m.choose(w) }
        let before = ins.snapshot(); save(before, dir, "before.json")
        let t0 = Date(); await m.prepare(); let t1 = Date()
        await wait(0.6); save(ins.snapshot(), dir, "live.json")
        if let o = m.switchable().first(where: { $0.bundleID?.hasSuffix("budget") == true }) { await m.switchTo(o); await wait(0.6); save(ins.snapshot(), dir, "switched.json") }
        await m.checkNotesExposure()
        // A new app opens mid-scene: it should be noticed, hidden on request and shown again by Restore.
        if let i = CommandLine.arguments.firstIndex(of: "--arrival") {
            _ = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: CommandLine.arguments[i + 1]), configuration: { let c = NSWorkspace.OpenConfiguration(); c.activates = false; return c }())
            await wait(3); note(dir, "arrival.txt", "noticed: \(m.arrival?.name ?? "nothing")"); drawAll(dir, "arrival")
            let pid = m.arrival?.pid; await m.hideArrival()
            note(dir, "arrival.txt", "noticed: \(pid.map { NSRunningApplication(processIdentifier: $0)?.localizedName ?? "?" } ?? "nothing"), hidden after Hide: \(pid.flatMap { NSRunningApplication(processIdentifier: $0)?.isHidden } ?? false)")
        }
        let t2 = Date(); await m.restore(); let t3 = Date()
        // Compare before our own window returns to the front would be ideal; Clearstage is excluded from snapshots, so this is fair.
        await wait(0.8)
        let after = ins.snapshot(); save(after, dir, "after.json")
        let near = before.windows.allSatisfy { b in after.windows.contains { a in a.id == b.id && abs(a.frame.minX - b.frame.minX) < 2 && abs(a.frame.minY - b.frame.minY) < 2 && abs(a.frame.width - b.frame.width) < 2 && abs(a.frame.height - b.frame.height) < 2 } }
        let hid = Set(before.apps.filter(\.isHidden).map(\.pid)) == Set(after.apps.filter(\.isHidden).map(\.pid))
        save(Verdict(accessibility: m.capabilities.accessibility, screenRecording: m.capabilities.screenRecording, entries: m.receipt?.entries ?? [],
                     reportComplete: m.receipt?.isComplete ?? false, orderRestored: m.receipt?.orderRestored ?? false, framesMatch: near, hiddenStateMatches: hid,
                     stackingMatches: before.windows.map(\.id) == after.windows.map(\.id), frontAppMatches: before.windows.first?.pid == after.windows.first?.pid,
                     notesProbe: "\(m.notesExposure.map { "\($0)" } ?? "none")", prepareSeconds: t1.timeIntervalSince(t0), restoreSeconds: t3.timeIntervalSince(t2)), dir, "verdict.json")
    }

    // MARK: Recorded tour with real clicks

    nonisolated static func find(_ label: String, prefix: Bool) -> CGRect? {
        func attr(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
        func walk(_ e: AXUIElement, _ depth: Int) -> CGRect? {
            let role = attr(e, kAXRoleAttribute) as? String
            if role == "AXButton" || role == "AXCheckBox" || role == "AXSwitch" {
                for k in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
                    if let s = attr(e, k) as? String, prefix ? s.hasPrefix(label) : s == label, let p = attr(e, kAXPositionAttribute), let z = attr(e, kAXSizeAttribute) {
                        var o = CGPoint.zero, sz = CGSize.zero
                        AXValueGetValue(p as! AXValue, .cgPoint, &o); AXValueGetValue(z as! AXValue, .cgSize, &sz); return CGRect(origin: o, size: sz)
                    }
                }
            }
            guard depth < 40, let c = attr(e, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
            for x in c { if let r = walk(x, depth + 1) { return r } }
            return nil
        }
        let app = AXUIElementCreateApplication(getpid())
        for w in (attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? []) + (attr(app, kAXChildrenAttribute) as? [AXUIElement] ?? []) { if let r = walk(w, 0) { return r } }
        return nil
    }
    static func glide(to p: CGPoint, _ secs: Double = 0.7) async {
        let s = CGEvent(source: nil)?.location ?? .zero, n = Int(secs * 90)
        for i in 1 ... n {
            let t = Double(i) / Double(n), e = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: s.x + (p.x - s.x) * e, y: s.y + (p.y - s.y) * e), mouseButton: .left)?.post(tap: .cghidEventTap)
            await wait(secs / Double(n))
        }
    }
    static func click(_ label: String, prefix: Bool = false, _ log: inout [String]) async {
        let r = await Task.detached { find(label, prefix: prefix) }.value
        guard let r else { log.append("NOT FOUND \(label)"); return }
        let p = CGPoint(x: r.midX, y: r.midY); await glide(to: p); await wait(0.15)
        for t in [CGEventType.leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap); await wait(0.07) }
        log.append("clicked \(label) at \(p)")
    }

    static func tour(_ d: AppDelegate, _ dir: URL) async throws {
        guard #available(macOS 15, *) else { return }
        let m = d.model
        await gather(m)
        m.sceneID = m.scenes[0].id
        let c = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        // Leave out every app that is not ours, including the Dock, menu bar and notifications.
        let strangers = c.applications.filter { !$0.bundleIdentifier.hasPrefix("app.clearstage.") }
        let filter = SCContentFilter(display: c.displays[0], excludingApplications: strangers, exceptingWindows: [])
        let cfg = SCStreamConfiguration()
        cfg.width = c.displays[0].width * 2; cfg.height = c.displays[0].height * 2; cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60); cfg.showsCursor = true
        let stream = SCStream(filter: filter, configuration: cfg, delegate: nil)
        let rc = SCRecordingOutputConfiguration(); rc.outputURL = dir.appendingPathComponent("tour.mov"); rc.outputFileType = .mov; rc.videoCodecType = .h264
        try? FileManager.default.removeItem(at: rc.outputURL)
        let sink = Sink(); let out = SCRecordingOutput(configuration: rc, delegate: sink)
        try stream.addRecordingOutput(out)
        d.window.orderOut(nil); m.stopWatching()
        let screen = CGRect(x: 0, y: 0, width: c.displays[0].width, height: c.displays[0].height)
        CGWarpMouseCursorPosition(CGPoint(x: screen.midX + 200, y: screen.maxY - 80))
        await wait(0.4)
        let before = m.inspector.snapshot(); var log: [String] = []; let start = Date()
        func mark(_ s: String) { log.append(String(format: "%.2f  %@", Date().timeIntervalSince(start), s)) }
        try await stream.startCapture()
        mark("messy desktop"); await wait(2.2)
        d.showWindow(); mark("preflight opens"); await wait(1.6)
        await click("Planner", prefix: true, &log); mark("window chosen"); await wait(2.4)
        await click("Prepare", prefix: true, &log); mark("prepare pressed"); await wait(3.6)
        await click("Switch window", &log); await wait(1.4)
        await click("Ledger", prefix: true, &log); mark("switched"); await wait(2.4)
        await click("Switch window", &log); await wait(1.1)
        await click("Planner", prefix: true, &log); await wait(1.8)
        await click("Pause", &log); mark("paused"); await wait(2.4)
        await click("Resume", &log); await wait(1.2)
        await click("Restore", &log); mark("restore pressed"); await wait(3.4)
        d.window.orderOut(nil); mark("back"); await wait(1.4)
        try await stream.stopCapture(); await sink.finished()
        let after = m.inspector.snapshot()
        log.append("windows identical: \(before.windows == after.windows)")
        note(dir, "tour.txt", log.joined(separator: "\n"))
    }
    @available(macOS 15, *) final class Sink: NSObject, SCRecordingOutputDelegate, @unchecked Sendable {
        private var done = false
        func recordingOutputDidFinishRecording(_ o: SCRecordingOutput) { done = true }
        func finished() async { for _ in 0 ..< 100 where !done { try? await Task.sleep(for: .milliseconds(100)) } }
    }
}
#endif
