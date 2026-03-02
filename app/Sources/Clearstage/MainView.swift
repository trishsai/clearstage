import ClearstageKit
import SwiftUI

struct MainView: View {
    @Bindable var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            SceneBar(model: model)
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 0) {
                    Headline(model: model)
                    StageMap(model: model).padding(.top, 20)
                    WindowPicker(model: model).padding(.top, 16)
                }.frame(maxWidth: .infinity, alignment: .topLeading)
                Preflighter(model: model).frame(width: 320)
            }.padding(.horizontal, 28).padding(.top, 20).padding(.bottom, 24)
        }
        .frame(minWidth: 940, minHeight: 640)
        .background(Tone.paper).foregroundStyle(Tone.ink)
        .overlay { if let s = model.interrupted { InterruptedView(model: model, session: s).transition(.opacity) } }
        .animation(Motion.quick, value: model.interrupted == nil)
        .sheet(item: $model.sheet) { s in
            switch s {
            case .permission(let p): PermissionSheet(model: model, permission: p)
            case .editor(let sc): SceneEditor(model: model, draft: sc)
            case .settings: SettingsSheet(model: model)
            }
        }
    }
}

// MARK: Scenes

private struct SceneBar: View {
    @Bindable var model: AppModel
    @Namespace private var ns
    var body: some View {
        HStack(spacing: 2) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(model.scenes) { s in
                        let on = s.id == model.sceneID
                        Button { withAnimation(Motion.settling()) { model.sceneID = s.id } } label: {
                            Text(s.name).font(.system(size: 13, weight: on ? .semibold : .medium)).foregroundStyle(on ? Tone.ink : Tone.ink2)
                                .padding(.horizontal, 12).frame(height: 28)
                                .background { if on { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Tone.mist).matchedGeometryEffect(id: "tab", in: ns) } }
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                            .contextMenu {
                                Button("Edit \(s.name)…") { model.sheet = .editor(s) }
                                if !s.isBuiltIn { Button("Delete \(s.name)", role: .destructive) { model.delete(s) } }
                            }
                    }
                }
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Button("Edit scene") { model.sheet = .editor(model.scene) }.buttonStyle(QuietButton())
            Button { model.sheet = .editor(StageScene(name: "", symbol: "square.stack")) } label: { Image(systemName: "plus") }
                .buttonStyle(QuietButton()).help("New scene").accessibilityLabel("New scene")
            Button { model.sheet = .settings } label: { Image(systemName: "gearshape") }
                .buttonStyle(QuietButton()).help("Settings").accessibilityLabel("Settings")
        }
        .padding(.leading, 88).padding(.trailing, 16).frame(height: 52)
    }
}

// MARK: The answer to "what will be on screen?"

private struct Headline: View {
    let model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline1).tracking(-0.5).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if let e = model.errorText {
                Label(e, systemImage: "exclamationmark.triangle.fill").font(.system(size: 14)).foregroundStyle(Tone.attention)
            } else if let r = model.receipt {
                Label(r.summary, systemImage: r.isComplete ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(r.isComplete ? Tone.ready : Tone.attention)
                if !r.isComplete { Button("Try again") { Task { await model.retryRestore() } }.buttonStyle(QuietButton()) }
                ForEach(r.failures) { f in if case .failed(let why) = f.state { Text("\(f.change.summary): \(why)").font(.small).foregroundStyle(Tone.ink2) } }
            } else {
                Text(sub).font(.system(size: 14)).foregroundStyle(Tone.ink2)
            }
        }
    }
    private var title: String {
        guard let w = model.primary else { return "Open the window you want to present" }
        let many = model.selectedWindows.count > 1
        let name = many ? model.selectedWindows.map(\.appName).formatted(.list(type: .and)) : (w.title?.isEmpty == false ? w.title! : w.appName)
        let arranged = !model.targets.isEmpty
        var how = "where it is"
        if arranged {
            switch model.scene.layout {
            case .keep: break
            case .centered: how = "centred"
            case .fill: how = "filling the screen"
            case .widescreen: how = "in a 16:9 frame"
            case .sideBySide: how = many ? "side by side" : "centred"
            }
        }
        let clean = model.effectiveActions.contains { $0.kind == .cleanDesktop }
        return "\(name), \(how)" + (clean ? (arranged ? " on a clean desktop" : ", on a clean desktop") : "")
    }
    private var sub: String {
        model.primary == nil ? "It will appear here as soon as it is open on this Space."
            : "What \(model.display?.name ?? "this display") will show after you press Prepare."
    }
}

// MARK: The stage: a scale map of the real display

private struct StageMap: View {
    let model: AppModel
    @State private var after = true
    @State private var hovered: CGWindowID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            map
            HStack(spacing: 10) {
                Text(caption).font(.small).foregroundStyle(Tone.ink2).fixedSize(horizontal: false, vertical: true)
                Spacer()
                HStack(spacing: 2) {
                    toggle("Now", on: !after) { after = false }
                    toggle("After Prepare", on: after) { after = true }
                }.padding(2).background(Tone.mist.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
        .onAppear { settle() }
        .onChange(of: model.primary?.id) { settle() }
    }

    private var caption: String {
        model.capabilities.screenRecording
            ? "Local preview. Your meeting app decides what it sends. The menu bar and Dock stay visible."
            : "A map of your display, to scale. The menu bar and Dock stay visible."
    }

    /// Show the workspace as it is, then let the windows settle.
    private func settle() {
        guard !Motion.reduced else { after = true; return }
        after = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { withAnimation(Motion.settling()) { after = true } }
    }
    private func toggle(_ t: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button { withAnimation(Motion.settling()) { act() } } label: {
            Text(t).font(.system(size: 12, weight: .medium)).foregroundStyle(on ? Tone.ink : Tone.ink2)
                .padding(.horizontal, 10).frame(height: 24)
                .background(on ? Tone.raised : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var map: some View {
        let d = model.display?.frame ?? CGRect(x: 0, y: 0, width: 1470, height: 956)
        let clean = model.effectiveActions.contains { $0.kind == .cleanDesktop }
        let tone = Tone.backdrop(model.scene.backdrop)
        return GeometryReader { g in
            let k = g.size.width / d.width
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Tone.mistDeep, Tone.mist], startPoint: .top, endPoint: .bottom)
                LinearGradient(colors: [tone.0, tone.1], startPoint: .top, endPoint: .bottom).opacity(after && clean ? 1 : 0)
                Rectangle().fill(Color.white.opacity(0.35)).frame(height: 24 * k)
                if after, clean {
                    ForEach(model.selectedWindows) { w in
                        let f = rect(w, d, k)
                        RoundedRectangle(cornerRadius: 24 * k + 4, style: .continuous).fill(.white.opacity(model.scene.backdrop == .ink ? 0.07 : 0.4))
                            .frame(width: f.width + 14, height: f.height + 14).offset(x: f.minX - 7, y: f.minY - 7)
                    }.transition(.opacity)
                }
                ForEach(model.workspace.windows.reversed()) { w in tile(w, d, k) }
            }
        }
        .aspectRatio(d.width / d.height, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Tone.hairline))
        .accessibilityElement(children: .contain).accessibilityLabel(after ? "Display after Prepare" : "Display now")
    }

    private func rect(_ w: WindowInfo, _ d: CGRect, _ k: CGFloat) -> CGRect {
        let f = after ? (model.targets[w.id] ?? w.frame) : w.frame
        return CGRect(x: (f.minX - d.minX) * k, y: (f.minY - d.minY) * k, width: f.width * k, height: f.height * k)
    }

    @ViewBuilder private func tile(_ w: WindowInfo, _ d: CGRect, _ k: CGFloat) -> some View {
        let chosen = model.selection.contains(w.id)
        let leaves = !chosen && (model.willHide.contains(w.pid) || siblingLeaves(w))
        let f = rect(w, d, k)
        let away = after && leaves
        // Leaving windows drift a little outward, along the line they came from.
        let dx = away && !Motion.reduced ? (w.frame.midX - d.midX) * k * 0.10 : 0
        let dy = away && !Motion.reduced ? (w.frame.midY - d.midY) * k * 0.10 : 0
        Button { model.choose(w, adding: NSEvent.modifierFlags.contains(.command)) } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Tone.raised)
                if let img = model.previews[w.id] {
                    // Cropping a very different shape would mislead, so show all of it instead.
                    let same = abs((img.size.width / max(1, img.size.height)) / (f.width / max(1, f.height)) - 1) < 0.2
                    Image(nsImage: img).resizable().aspectRatio(contentMode: same ? .fill : .fit).padding(same ? 0 : f.height * 0.05).frame(width: f.width, height: f.height).clipped()
                } else {
                    VStack(spacing: 6) {
                        AppIcon(pid: w.pid, size: min(44, f.height * 0.4))
                        if f.height > 90 { Text(w.appName).font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.ink2).lineLimit(1) }
                    }.padding(6)
                }
            }
            .frame(width: f.width, height: f.height)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(hovered == w.id && !chosen ? Tone.ready : Tone.hairline, lineWidth: hovered == w.id && !chosen ? 2 : 1))
            .shadow(color: .black.opacity(chosen && after ? 0.20 : 0.10), radius: chosen && after ? 12 : 4, y: chosen && after ? 5 : 2)
        }
        .buttonStyle(.plain).onHover { hovered = $0 ? w.id : nil }
        .opacity(away ? 0 : 1).scaleEffect(away && !Motion.reduced ? 0.95 : 1)
        .offset(x: f.minX + dx, y: f.minY + dy)
        .allowsHitTesting(!away).accessibilityHidden(away)
        .accessibilityLabel("\(w.appName)\(w.title.map { ", \($0)" } ?? "")").accessibilityAddTraits(chosen ? .isSelected : [])
    }
    private func siblingLeaves(_ w: WindowInfo) -> Bool {
        w.pid == model.primary?.pid && model.effectiveActions.contains { $0.kind == .minimizeSiblings && $0.readiness == .ready }
    }
}

// MARK: Picking a window

private struct WindowPicker: View {
    let model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Present").font(.section)
                Text(model.workspace.windows.isEmpty ? "No windows on this Space yet" : "Command-click to add a second window").font(.small).foregroundStyle(Tone.ink2)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ordered) { w in
                        let on = model.selection.contains(w.id)
                        Button { withAnimation(Motion.settling()) { model.choose(w, adding: NSEvent.modifierFlags.contains(.command)) } } label: {
                            HStack(spacing: 8) {
                                AppIcon(pid: w.pid, size: 24)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(w.appName).font(.system(size: 13, weight: .medium))
                                    if let t = w.title, !t.isEmpty, t != w.appName { Text(t).font(.system(size: 11)).foregroundStyle(Tone.ink2) }
                                }.lineLimit(1).frame(maxWidth: 130, alignment: .leading)
                            }
                            .padding(.leading, 8).padding(.trailing, 12).frame(height: 42)
                            .background(on ? Tone.raised : Tone.mist.opacity(0.45), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(on ? Tone.ready : .clear, lineWidth: 2))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }.padding(1)
            }
        }
    }
    /// Steady order: a chip must not move while someone is reaching for it.
    private var ordered: [WindowInfo] { model.workspace.windows.sorted { ($0.appName, $0.id) < ($1.appName, $1.id) } }
}

// MARK: Preflight

private struct Preflighter: View {
    let model: AppModel
    @State private var openApps = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("When you press Prepare").font(.section)
                        ForEach(model.actions) { a in ActionRow(model: model, action: a, openApps: $openApps) }
                        if model.actions.isEmpty { Text("Nothing yet. Choose a window and the plan appears here.").font(.small).foregroundStyle(Tone.ink2) }
                    }
                    group("Needs your attention", .confirmedIssue)
                    group("Checked", .confirmedOK)
                    group("Clearstage can’t see", .cannotInspect)
                }.padding(.bottom, 28).frame(maxWidth: .infinity, alignment: .leading)
            }.mask { VStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 28) } }
            VStack(spacing: 8) {
                Button { Task { await model.prepare() } } label: {
                    HStack { Text("Prepare"); Spacer(); Text("⌃⌥⌘P").font(.system(size: 13, weight: .medium)).opacity(0.75) }
                }.buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction).disabled(model.primary == nil || model.phase != .preflight)
                Text("Restore undoes all of it, any time.").font(.small).foregroundStyle(Tone.ink2)
            }.padding(.top, 14)
        }
    }
    @ViewBuilder private func group(_ title: String, _ c: Finding.Certainty) -> some View {
        let f = (model.report?.findings ?? []).filter { $0.certainty == c }
        if !f.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.section)
                ForEach(f) { FindingRow(model: model, finding: $0) }
            }
        }
    }
}

private struct ActionRow: View {
    let model: AppModel
    let action: PlannedAction
    @Binding var openApps: Bool
    var body: some View {
        let skipped = model.skipped.contains(action.kind)
        HStack(alignment: .top, spacing: 11) {
            Button { withAnimation(Motion.settling()) { model.toggleSkip(action.kind) } } label: {
                Image(systemName: glyph(skipped)).font(.system(size: 17)).foregroundStyle(tint(skipped)).frame(width: 20, height: 20)
                    .contentTransition(.symbolEffect(.replace))
            }.buttonStyle(.plain).allowsHitTesting(action.kind != .bringForward && action.readiness == .ready)
                .help(skipped ? "Include this step" : "Skip this step this time")
                .accessibilityLabel("\(action.title), \(skipped ? "skipped" : "included")")
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title).font(.row).foregroundStyle(skipped ? Tone.ink2 : Tone.ink).strikethrough(skipped)
                Text(action.detail).font(.small).foregroundStyle(Tone.ink2).fixedSize(horizontal: false, vertical: true)
                if case .needs(let p) = action.readiness {
                    Button("Allow \(p.name)…") { model.sheet = .permission(p) }.buttonStyle(QuietButton(tint: Tone.attention)).padding(.top, 5)
                }
                if action.kind == .hideApps, !skipped { apps.padding(.top, 6) }
            }
        }
    }
    private var apps: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(Motion.quick) { openApps.toggle() } } label: {
                HStack(spacing: 5) {
                    HStack(spacing: -4) { ForEach(action.apps.prefix(6)) { AppIcon(pid: $0.pid, size: 20) } }
                    Text(openApps ? "Done" : "Keep one visible").font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.ink2)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Tone.ink2).rotationEffect(.degrees(openApps ? 180 : 0))
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if openApps {
                ForEach(model.workspace.apps.filter { a in action.apps.contains(a) || model.exempt.contains(a.bundleID ?? "") }) { a in
                    let kept = model.exempt.contains(a.bundleID ?? "")
                    HStack(spacing: 7) {
                        AppIcon(pid: a.pid, size: 18); Text(a.name).font(.small); Spacer()
                        Button(kept ? "Hide" : "Keep") { withAnimation(Motion.settling()) { model.toggleKeep(a) } }.buttonStyle(QuietButton())
                    }
                }
            }
        }
    }
    private func glyph(_ s: Bool) -> String {
        if s { return "circle" }
        return switch action.readiness { case .ready: "checkmark.circle.fill"; case .needs: "lock.circle"; case .unavailable: "minus.circle" }
    }
    private func tint(_ s: Bool) -> Color { s ? Tone.ink2 : action.readiness == .ready ? Tone.ready : Tone.attention }
}

private struct FindingRow: View {
    let model: AppModel
    let finding: Finding
    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: finding.certainty == .confirmedIssue ? "exclamationmark.circle.fill" : finding.certainty == .confirmedOK ? "checkmark" : "circle.dashed")
                .font(.system(size: finding.certainty == .confirmedOK ? 12 : 17, weight: finding.certainty == .confirmedOK ? .bold : .regular))
                .foregroundStyle(finding.certainty == .confirmedIssue ? Tone.attention : finding.certainty == .confirmedOK ? Tone.ready : Tone.ink2)
                .frame(width: 20, height: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(finding.title).font(.row).fixedSize(horizontal: false, vertical: true)
                Text(finding.detail).font(.small).foregroundStyle(Tone.ink2).fixedSize(horizontal: false, vertical: true)
                if let p = finding.permission { Button("Allow \(p.name)…") { model.sheet = .permission(p) }.buttonStyle(QuietButton(tint: Tone.attention)).padding(.top, 5) }
                else if let u = finding.settingsURL { Button("Open System Settings") { NSWorkspace.shared.open(u) }.buttonStyle(QuietButton()).padding(.top, 5) }
            }
        }
    }
}

extension Permission {
    var name: String { self == .accessibility ? "Accessibility" : "Screen Recording" }
}
