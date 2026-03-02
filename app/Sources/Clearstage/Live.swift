import AppKit
import ClearstageKit
import SwiftUI

/// A panel that never takes focus from the app being presented.
final class QuietPanel: NSPanel {
    var takesKeys = false
    override var canBecomeKey: Bool { takesKeys }
    init(content: NSView, movable: Bool, style: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]) {
        super.init(contentRect: CGRect(origin: .zero, size: content.fittingSize), styleMask: style, backing: .buffered, defer: false)
        contentView = content
        level = NSWindow.Level(NSWindow.Level.floating.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        isMovableByWindowBackground = movable; hidesOnDeactivate = false; isReleasedWhenClosed = false
        animationBehavior = .none
        // Asks capture to skip this window. Newer capture paths may ignore it, so
        // the app never promises it: CaptureExclusion.probe() tells the user.
        sharingType = .none
        #if LAB
        if CommandLine.arguments.contains("tour") { sharingType = .readOnly } // so the demo recording can show the control
        #endif
    }
}

@MainActor final class LiveController {
    private let model: AppModel
    private var pill: QuietPanel?
    private var notes: QuietPanel?
    private let cover = Cover()
    init(model: AppModel) {
        self.model = model
        model.onCover = { [weak self] on, s in self?.cover.set(on, frame: self?.stageFrame(s), tone: s?.scene.backdrop ?? .mist) }
    }
    private func stageFrame(_ s: StageSession?) -> CGRect? {
        guard let id = s?.stage.first?.windowID else { return nil }
        return model.inspector.snapshot().windows.first { $0.id == id }?.frame ?? s?.before.windows.first { $0.id == id }?.frame
    }
    private var screen: NSScreen {
        let f = stageFrame(model.session) ?? .zero
        return NSScreen.screens.max { CGRect(origin: Backdrop.topLeft(of: $0), size: $0.frame.size).intersection(f).area < CGRect(origin: Backdrop.topLeft(of: $1), size: $1.frame.size).intersection(f).area } ?? NSScreen.screens[0]
    }

    func showPill() {
        guard pill == nil else { return }
        let host = NSHostingView(rootView: LiveControl(model: model) { [weak self] in self?.resize($0) })
        host.sizingOptions = []
        let p = QuietPanel(content: host, movable: true)
        let v = screen.visibleFrame, size = CGSize(width: 504, height: 90)
        p.setFrame(CGRect(x: v.midX - size.width / 2, y: v.minY + 6, width: size.width, height: size.height), display: true)
        p.orderFrontRegardless(); pill = p
    }
    /// The surface grows upward from where the control sits.
    private func resize(_ s: CGSize) {
        guard let p = pill, s.width > 1, abs(p.frame.width - s.width) > 0.5 || abs(p.frame.height - s.height) > 0.5 else { return }
        p.setFrame(CGRect(x: p.frame.midX - s.width / 2, y: p.frame.minY, width: s.width, height: s.height), display: true)
    }
    func hidePill() { pill?.close(); pill = nil }

    func showNotes() {
        guard notes == nil else { return }
        let host = NSHostingView(rootView: NotesView(model: model))
        host.sizingOptions = []
        let p = QuietPanel(content: host, movable: true, style: [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView])
        p.takesKeys = true; p.title = "Speaker notes"; p.titlebarAppearsTransparent = true; p.titleVisibility = .hidden
        p.isOpaque = true; p.backgroundColor = NSColor(Tone.paper); p.hasShadow = true
        // Another display is the only place we can be sure is out of a whole-display share.
        let stage = screen, other = NSScreen.screens.first { $0 != stage }, v = (other ?? stage).visibleFrame
        p.setFrame(CGRect(x: v.maxX - 340 - 16, y: v.maxY - 300 - 16, width: 340, height: 300), display: true)
        p.minSize = CGSize(width: 260, height: 180)
        p.orderFrontRegardless(); notes = p
        Task { await model.checkNotesExposure() }
    }
    func hideNotes() { notes?.close(); notes = nil }
    var notesOnStageDisplay: Bool { NSScreen.screens.count < 2 }
}

struct LiveControl: View {
    @Bindable var model: AppModel
    var onSize: (CGSize) -> Void
    enum Drawer { case none, switcher, review }
    @State private var drawer = Drawer.none
    @State private var options: [WindowInfo] = []
    @State private var arrived = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if drawer == .switcher { switcher.transition(.opacity) }
            if drawer == .review { review.transition(.opacity) }
            if let a = model.arrival, model.phase == .live { arrival(a).transition(.opacity) }
            bar
        }
        .frame(width: 456)
        .animation(Motion.quick, value: model.arrival?.pid)
        .foregroundStyle(Tone.pillText)
        .background(Tone.pill, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(.white.opacity(0.13)))
        .shadow(color: .black.opacity(0.28), radius: 12, y: 5)
        .padding(EdgeInsets(top: 16, leading: 24, bottom: 20, trailing: 24))
        .fixedSize()
        .background(GeometryReader { g in Color.clear.onAppear { onSize(g.size) }.onChange(of: g.size) { onSize($1) } })
        .frame(maxHeight: .infinity, alignment: .bottom)
        .opacity(arrived ? 1 : 0).offset(y: arrived || Motion.reduced ? 0 : 10)
        .onAppear { withAnimation(Motion.settling()) { arrived = true } }
        .onChange(of: model.pausedAt == nil) { _, running in withAnimation(Motion.quick) { drawer = running ? .none : .review } }
        .environment(\.colorScheme, .dark)
    }

    private var bar: some View {
        HStack(spacing: 4) {
            Mark(seated: model.phase == .live ? 1 : 0, frame: Tone.pillText, window: model.pausedAt == nil ? Tone.pillReady : Tone.pillSoft)
                .frame(width: 20, height: 20).animation(Motion.settling(), value: model.phase).padding(.trailing, 6)
            VStack(alignment: .leading, spacing: 0) {
                Text(model.session?.scene.name ?? "Clearstage").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 1)) { t in status(t.date) }
            }
            Spacer(minLength: 8)
            if model.phase == .live {
                pillButton("Switch window", on: drawer == .switcher) {
                    if drawer != .switcher { options = model.switchable() }
                    withAnimation(Motion.quick) { drawer = drawer == .switcher ? .none : .switcher }
                }
                pillButton(model.pausedAt == nil ? "Pause" : "Resume", on: false) { model.togglePause() }
                Button { Task { await model.restore() } } label: {
                    Text("Restore").font(.system(size: 13, weight: .semibold)).foregroundStyle(Tone.pill).padding(.horizontal, 13).frame(height: 32)
                        .background(Tone.pillText, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Put everything back (⌃⌥⌘R)")
            }
        }.padding(.leading, 14).padding(.trailing, 9).frame(height: 50)
    }
    @ViewBuilder private func status(_ now: Date) -> some View {
        let e = model.elapsed(at: now)
        Group {
            if model.phase == .preparing { Text("Setting the stage") }
            else if model.phase == .restoring { Text("Putting things back") }
            else if let m = model.liveMessage { Text(m).foregroundStyle(Color(hex: 0xE0A458)) }
            else {
                let over = model.session?.scene.targetMinutes.map { e > Double($0) * 60 } ?? false
                Text((model.pausedAt == nil ? "Live " : "Paused ") + clock(e) + (model.session?.scene.targetMinutes.map { " / \($0):00" } ?? ""))
                    .foregroundStyle(over ? Color(hex: 0xE0A458) : Tone.pillSoft)
            }
        }.font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(Tone.pillSoft).lineLimit(1)
    }
    private func clock(_ t: TimeInterval) -> String {
        let s = Int(t); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    private func pillButton(_ t: String, on: Bool, _ act: @escaping () -> Void) -> some View { Button(t, action: act).buttonStyle(PillButton(on: on)) }

    private func arrival(_ a: AppInfo) -> some View {
        HStack(spacing: 9) {
            AppIcon(pid: a.pid, size: 22)
            Text("\(a.name) is showing too").font(.system(size: 13, weight: .medium)).foregroundStyle(Color(hex: 0xE0A458)).lineLimit(1)
            Spacer(minLength: 8)
            pillButton("Keep", on: false) { model.keepArrival() }
            pillButton("Hide", on: true) { Task { await model.hideArrival() } }
        }.padding(.leading, 14).padding(.trailing, 9).padding(.top, 9).accessibilityElement(children: .contain)
    }
    private var switcher: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Bring another window on stage").font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.pillSoft).padding(.horizontal, 8).padding(.bottom, 4)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 2) {
                    ForEach(options) { w in
                        let on = model.session?.stage.contains { $0.windowID == w.id } ?? false
                        Button { Task { withAnimation(Motion.quick) { drawer = .none }; await model.switchTo(w) } } label: {
                            HStack(spacing: 9) {
                                AppIcon(pid: w.pid, size: 22)
                                Text(w.appName).font(.system(size: 13, weight: .medium))
                                Text(w.title == w.appName ? "" : w.title ?? "").font(.system(size: 13)).foregroundStyle(Tone.pillSoft).lineLimit(1)
                                Spacer(); if on { Text("On stage").font(.system(size: 12)).foregroundStyle(Tone.pillReady) }
                            }
                        }.buttonStyle(PillRow()).disabled(on)
                    }
                }
            }.frame(height: min(210, CGFloat(options.count) * 38))
        }.padding(EdgeInsets(top: 13, leading: 8, bottom: 6, trailing: 8))
    }
    private var review: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $model.covering) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Cover this display").font(.system(size: 13, weight: .medium))
                    Text("For whole-screen sharing. A single shared window keeps showing.").font(.system(size: 12)).foregroundStyle(Tone.pillSoft)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.toggleStyle(.switch).tint(Tone.pillReady).padding(.horizontal, 8).padding(.bottom, 6)
            Text("What Clearstage changed").font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.pillSoft).padding(.horizontal, 8)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(model.session?.entries ?? []) { e in
                        HStack(spacing: 9) {
                            Image(systemName: e.change.symbol).font(.system(size: 13)).foregroundStyle(Tone.pillSoft).frame(width: 20)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(e.change.summary).font(.system(size: 13)).lineLimit(1)
                                if case .failed(let why) = e.state { Text(why).font(.system(size: 12)).foregroundStyle(Color(hex: 0xE0A458)).lineLimit(2) }
                            }
                            Spacer()
                            switch e.state {
                            case .applied: Button("Put back") { Task { await model.undo(e) } }.buttonStyle(PillButton(on: false))
                            case .restored: Text("Put back").font(.system(size: 12)).foregroundStyle(Tone.pillReady)
                            default: EmptyView()
                            }
                        }.padding(.horizontal, 8).frame(minHeight: 34)
                    }
                }
            }.frame(height: min(204, CGFloat(model.session?.entries.count ?? 0) * 34))
        }.padding(EdgeInsets(top: 13, leading: 8, bottom: 6, trailing: 8))
    }
}

private struct PillButton: ButtonStyle {
    var on: Bool
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .medium)).foregroundStyle(Tone.pillText).lineLimit(1).fixedSize()
            .padding(.horizontal, 10).frame(height: 32)
            .background(.white.opacity(configuration.isPressed ? 0.20 : on ? 0.16 : hover ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle()).onHover { hover = $0 }
    }
}
private struct PillRow: ButtonStyle {
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.padding(.horizontal, 8).frame(height: 36)
            .background(.white.opacity(configuration.isPressed ? 0.18 : hover ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle()).onHover { hover = $0 }
    }
}

struct NotesView: View {
    let model: AppModel
    @State private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: safe ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(safe ? Tone.ready : Tone.attention)
                Text(exposure).foregroundStyle(Tone.ink).fixedSize(horizontal: false, vertical: true)
            }.font(.small).padding(.horizontal, 16).padding(.top, 34).padding(.bottom, 8)
            TextEditor(text: $text).font(.system(size: 17)).lineSpacing(4).scrollContentBackground(.hidden).padding(.horizontal, 11).accessibilityLabel("Speaker notes")
                .overlay(alignment: .topLeading) { if text.isEmpty { Text("Type what you want to remember").font(.system(size: 17)).foregroundStyle(Tone.ink2).padding(.leading, 16).allowsHitTesting(false) } }
        }.background(Tone.paper).foregroundStyle(Tone.ink)
            .onAppear { text = model.session?.scene.notes ?? "" }.onChange(of: text) { model.updateNotes($1) }
    }
    private var otherDisplay: Bool { NSScreen.screens.count > 1 }
    private var safe: Bool { otherDisplay }
    private var exposure: String {
        if otherDisplay { return "On your other display. Share the stage display or one window and these stay private." }
        switch model.notesExposure {
        case .excluded?: return "A capture test on this Mac left this window out. Other apps may differ, so sharing one window is still the safe choice."
        case .visible?: return "Whole-screen sharing will show these notes. Share just your window to keep them private."
        default: return "Whole-screen sharing may show these notes. Share just your window to keep them private."
        }
    }
}
