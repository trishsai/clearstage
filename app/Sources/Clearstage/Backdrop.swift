import AppKit
import ClearstageKit
import SwiftUI

/// A window that sits above the desktop icons and below every normal window. It
/// covers the desktop instead of changing Finder's settings, so nothing needs
/// undoing if Clearstage stops: the window simply goes with it.
@MainActor final class Backdrop: StageSurface {
    @MainActor @Observable final class State {
        var tone: BackdropTone = .mist
        var frames: [CGRect] = [] // in the display's own coordinates
        var visible = false
    }
    private var windows: [(NSWindow, State, DisplayInfo?)] = []

    func present(tone: BackdropTone, around frames: [CGRect], display: DisplayInfo?) {
        dismissNow()
        for screen in NSScreen.screens {
            let st = State(); st.tone = tone
            let origin = Self.topLeft(of: screen)
            st.frames = frames.filter { CGRect(origin: origin, size: screen.frame.size).intersects($0) }.map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
            w.ignoresMouseEvents = true; w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            w.contentView = NSHostingView(rootView: BackdropView(state: st))
            w.setFrame(screen.frame, display: true)
            w.orderFrontRegardless()
            windows.append((w, st, display))
            DispatchQueue.main.async { withAnimation(Motion.settling()) { st.visible = true } }
        }
    }
    func update(around frames: [CGRect]) {
        for (w, st, _) in windows {
            guard let s = w.screen else { continue }
            let o = Self.topLeft(of: s)
            withAnimation(Motion.settling()) {
                st.frames = frames.filter { CGRect(origin: o, size: s.frame.size).intersects($0) }.map { $0.offsetBy(dx: -o.x, dy: -o.y) }
            }
        }
    }
    func dismiss() {
        let old = windows; windows = []
        for (_, st, _) in old { withAnimation(.easeOut(duration: 0.28)) { st.visible = false } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { old.forEach { $0.0.close() } }
    }
    private func dismissNow() { windows.forEach { $0.0.close() }; windows = [] }

    static func topLeft(of s: NSScreen) -> CGPoint { CGPoint(x: s.frame.minX, y: NSScreen.screens[0].frame.maxY - s.frame.maxY) }
}

private struct BackdropView: View {
    let state: Backdrop.State
    var body: some View {
        let c = Tone.backdrop(state.tone), dark = state.tone == .ink
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [c.0, c.1], startPoint: .top, endPoint: .bottom)
            // The quiet boundary: one lighter mat the window has settled onto.
            ForEach(Array(state.frames.enumerated()), id: \.offset) { _, f in
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.white.opacity(dark ? 0.06 : 0.34))
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(dark ? 0.10 : 0.5), lineWidth: 1))
                    .frame(width: f.width + 28, height: f.height + 28).offset(x: f.minX - 14, y: f.minY - 14)
                    .scaleEffect(state.visible || Motion.reduced ? 1 : 1.03)
            }
        }.opacity(state.visible ? 1 : 0).ignoresSafeArea()
    }
}

/// Covers one display while paused. Only affects people watching that whole display.
@MainActor final class Cover {
    private var window: NSWindow?
    func set(_ on: Bool, frame: CGRect?, tone: BackdropTone) {
        window?.close(); window = nil
        guard on, let screen = NSScreen.screens.max(by: { a, b in
            @MainActor func ov(_ s: NSScreen) -> CGFloat { CGRect(origin: Backdrop.topLeft(of: s), size: s.frame.size).intersection(frame ?? .zero).area }
            return ov(a) < ov(b)
        }) else { return }
        let c = Tone.backdrop(tone)
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.level = NSWindow.Level(NSWindow.Level.floating.rawValue + 1); w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        w.contentView = NSHostingView(rootView: ZStack {
            LinearGradient(colors: [c.0, c.1], startPoint: .top, endPoint: .bottom)
            Text("Back in a moment").font(.system(size: 40, weight: .semibold)).tracking(-0.8)
                .foregroundStyle(tone == .ink ? Color(hex: 0xF4F2EC) : Color(hex: 0x1B2127))
        }.ignoresSafeArea())
        w.setFrame(screen.frame, display: true); w.orderFrontRegardless(); window = w
    }
}
