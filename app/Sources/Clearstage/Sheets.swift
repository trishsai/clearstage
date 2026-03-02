import ClearstageKit
import SwiftUI

/// Our explanation comes before the macOS prompt, never after it.
struct PermissionSheet: View {
    let model: AppModel
    let permission: Permission
    @State private var asked = false
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(permission == .accessibility ? "Let Clearstage move windows" : "Let Clearstage preview windows").font(.system(size: 22, weight: .semibold)).tracking(-0.4)
            VStack(alignment: .leading, spacing: 12) {
                line("What it is for", permission == .accessibility
                    ? "Moving and resizing the window you present, minimising its other windows, and putting them all back. macOS files this under Accessibility."
                    : "Showing window titles and a small picture of the window you chose. macOS files this under Screen Recording.")
                line("What it is not for", permission == .accessibility
                    ? "Clearstage does not read what you type or what is inside your windows."
                    : "Previews stay in memory on this Mac. Nothing is recorded, saved or sent. macOS may ask you to confirm this again from time to time.")
                line("Without it", permission == .accessibility
                    ? "Hiding apps, the clean desktop and Restore still work. The window stays where it is."
                    : "Everything still works. You see app icons instead of pictures.")
            }
            if asked { Text("Turn on Clearstage in the list, then come back. \(permission == .screenRecording ? "macOS may ask you to reopen Clearstage." : "This closes by itself.")").font(.system(size: 13)).foregroundStyle(Tone.ink2) }
            HStack {
                Button("Not now") { model.sheet = nil }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Spacer()
                Button(asked ? "Open System Settings" : "Continue") {
                    if asked { Permissions.openSettings(permission) } else { Permissions.request(permission); asked = true }
                }.buttonStyle(PrimaryButton()).frame(width: 210).keyboardShortcut(.defaultAction)
            }
        }
        .padding(26).frame(width: 460).background(Tone.paper).foregroundStyle(Tone.ink)
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(1)); if asked, Permissions.status(permission) { model.sheet = nil; model.refresh() } } }
    }
    private func line(_ t: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(t).font(.section); Text(b).font(.system(size: 13)).foregroundStyle(Tone.ink2).fixedSize(horizontal: false, vertical: true) }
    }
}

struct SceneEditor: View {
    let model: AppModel
    @State var draft: StageScene
    @FocusState private var nameFocused: Bool
    private var isNew: Bool { !model.scenes.contains { $0.id == draft.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Name this scene", text: $draft.name).textFieldStyle(.plain).font(.system(size: 22, weight: .semibold)).focused($nameFocused)
                .disabled(draft.isBuiltIn).padding(.bottom, 18)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    block("Window") { HStack(spacing: 8) { ForEach(StageLayout.allCases, id: \.self) { layoutButton($0) } } }
                    block("Around it") {
                        Toggle("Hide other apps", isOn: $draft.hideOtherApps)
                        Toggle("Minimise other windows of the app I present", isOn: $draft.minimizeSiblingWindows)
                        Toggle("Cover the desktop and its icons", isOn: $draft.cleanDesktop)
                        if draft.cleanDesktop { HStack(spacing: 8) { ForEach(BackdropTone.allCases, id: \.self) { toneButton($0) } }.padding(.leading, 20) }
                        Toggle("Keep the display awake", isOn: $draft.keepAwake)
                    }
                    block("Apps that always stay") {
                        FlowRow(spacing: 6) {
                            ForEach(keepable, id: \.0) { b, n in
                                let on = draft.keepBundleIDs.contains(b)
                                Button { if on { draft.keepBundleIDs.removeAll { $0 == b } } else { draft.keepBundleIDs.append(b) } } label: { Label(n, systemImage: on ? "checkmark" : "plus") }
                                    .buttonStyle(QuietButton(tint: on ? Tone.ready : Tone.ink)).accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                    }
                    block("Focus") {
                        Picker("", selection: focusMode) { Text("Leave it alone").tag(0); Text("Remind me in preflight").tag(1); Text("Run my two shortcuts").tag(2) }.labelsHidden().pickerStyle(.menu).frame(width: 220, alignment: .leading)
                        if case .shortcuts(let on, let off) = draft.focus {
                            HStack { shortcutPicker("When I prepare", on) { draft.focus = .shortcuts(on: $0, off: off) }; shortcutPicker("When I restore", off) { draft.focus = .shortcuts(on: on, off: $0) } }
                            Text("macOS has no public way for an app to switch Focus. In Shortcuts, make one shortcut with Set Focus on and another with it off, then choose them here.").font(.small).foregroundStyle(Tone.ink2)
                        }
                    }
                    block("While presenting") {
                        HStack {
                            Text("Planned length"); TextField("No limit", value: $draft.targetMinutes, format: .number).frame(width: 74).textFieldStyle(.roundedBorder); Text("minutes").foregroundStyle(Tone.ink2)
                        }
                        Toggle("Show speaker notes", isOn: $draft.showNotes)
                        if draft.showNotes {
                            TextEditor(text: $draft.notes).font(.system(size: 13)).scrollContentBackground(.hidden).padding(8).frame(height: 96)
                                .background(Tone.raised, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Tone.hairline)).accessibilityLabel("Speaker notes")
                            Text("Notes open in their own window. If you share a whole display, keep them on another one.").font(.small).foregroundStyle(Tone.ink2)
                        }
                    }
                }.font(.system(size: 13)).toggleStyle(CheckStyle()).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 16)
            }.frame(height: 430)
            HStack {
                if !isNew, !draft.isBuiltIn { Button("Delete scene") { model.delete(draft); model.sheet = nil }.buttonStyle(QuietButton(tint: Tone.attention)) }
                Spacer()
                Button("Cancel") { model.sheet = nil }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button(isNew ? "Create scene" : "Save scene") { draft.name = draft.name.trimmingCharacters(in: .whitespaces); model.save(draft); model.sheet = nil }
                    .buttonStyle(PrimaryButton()).frame(width: 150).disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty).keyboardShortcut(.defaultAction)
            }.padding(.top, 14)
        }
        .padding(26).frame(width: 580).background(Tone.paper).foregroundStyle(Tone.ink).tint(Tone.readyFill)
        .onAppear { nameFocused = isNew }
    }

    private var keepable: [(String, String)] {
        var all = model.workspace.apps.compactMap { a in a.bundleID.map { ($0, a.name) } }
        for b in draft.keepBundleIDs where !all.contains(where: { $0.0 == b }) { all.append((b, b.components(separatedBy: ".").last ?? b)) }
        return all.sorted { $0.1 < $1.1 }
    }
    private var focusMode: Binding<Int> {
        Binding { switch draft.focus { case .leave: 0; case .guide: 1; case .shortcuts: 2 } }
        set: { draft.focus = $0 == 0 ? .leave : $0 == 1 ? .guide : .shortcuts(on: "", off: "") }
    }
    private func shortcutPicker(_ t: String, _ v: String, _ set: @escaping (String) -> Void) -> some View {
        Picker(t, selection: Binding(get: { v }, set: set)) { Text("Choose…").tag(""); ForEach(model.shortcuts ?? [], id: \.self) { Text($0).tag($0) } }
    }
    private func block<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 9) { Text(t).font(.section); c() }
    }
    private func toneButton(_ t: BackdropTone) -> some View {
        let c = Tone.backdrop(t), on = draft.backdrop == t
        return Button { draft.backdrop = t } label: {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 5).fill(LinearGradient(colors: [c.0, c.1], startPoint: .top, endPoint: .bottom)).frame(width: 30, height: 20).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(on ? Tone.ready : Tone.hairline, lineWidth: on ? 2 : 1))
                Text(t.rawValue.capitalized).fontWeight(on ? .semibold : .regular)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.trailing, 8).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func layoutButton(_ l: StageLayout) -> some View {
        let on = draft.layout == l
        return Button { withAnimation(Motion.quick) { draft.layout = l } } label: {
            VStack(spacing: 6) {
                LayoutGlyph(layout: l, on: on).frame(width: 88, height: 56)
                Text(l.name).font(.system(size: 12, weight: on ? .semibold : .regular))
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension StageLayout {
    var name: String { switch self { case .keep: "Leave it"; case .centered: "Centred"; case .fill: "Fill"; case .widescreen: "16:9"; case .sideBySide: "Two up" } }
}

struct LayoutGlyph: View {
    var layout: StageLayout, on: Bool
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let r: [CGRect] = switch layout {
            case .keep: [CGRect(x: 0.36, y: 0.2, width: 0.5, height: 0.5)]
            case .centered: [CGRect(x: 0.12, y: 0.12, width: 0.76, height: 0.76)]
            case .fill: [CGRect(x: 0.04, y: 0.06, width: 0.92, height: 0.88)]
            case .widescreen: [CGRect(x: 0.06, y: 0.15, width: 0.88, height: 0.7)]
            case .sideBySide: [CGRect(x: 0.05, y: 0.08, width: 0.435, height: 0.84), CGRect(x: 0.515, y: 0.08, width: 0.435, height: 0.84)]
            }
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Tone.mist)
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(on ? Tone.ready : .clear, lineWidth: 2))
            ForEach(Array(r.enumerated()), id: \.offset) { _, q in
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(on ? Tone.ready : Tone.ink2.opacity(0.55))
                    .frame(width: q.width * w, height: q.height * h).offset(x: q.minX * w, y: q.minY * h)
            }
        }
    }
}

struct SettingsSheet: View {
    let model: AppModel
    @AppStorage(Appearance.key) private var look = Appearance.light.rawValue
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Settings").font(.system(size: 22, weight: .semibold)).tracking(-0.4)
            VStack(alignment: .leading, spacing: 12) {
                Text("Permissions").font(.section)
                ForEach(Permission.allCases, id: \.self) { p in
                    let on = Permissions.status(p)
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Tone.ready : Tone.ink2).font(.system(size: 17))
                        VStack(alignment: .leading, spacing: 1) { Text(p.name).font(.row); Text(p == .accessibility ? "Moves windows and puts them back" : "Shows titles and local previews").font(.small).foregroundStyle(Tone.ink2) }
                        Spacer()
                        Button(on ? "Manage" : "Allow…") { if on { Permissions.openSettings(p) } else { model.sheet = .permission(p) } }.buttonStyle(QuietButton())
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Keyboard").font(.section)
                key("Prepare the current scene", "⌃⌥⌘P"); key("Restore the workspace", "⌃⌥⌘R")
            }
            HStack {
                Text("Appearance").font(.section); Spacer()
                Picker("Appearance", selection: $look) { ForEach(Appearance.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) } }.labelsHidden().frame(width: 150)
                    .onChange(of: look) { Appearance.apply() }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Your data").font(.section)
                Text("Scenes, notes and the record used by Restore are files on this Mac. Clearstage makes no network connections.").font(.small).foregroundStyle(Tone.ink2).fixedSize(horizontal: false, vertical: true)
                Button("Show in Finder") { NSWorkspace.shared.open(SessionJournal.defaultDirectory) }.buttonStyle(QuietButton())
            }
            HStack { Text(Self.version).font(.small).foregroundStyle(Tone.ink2).textSelection(.enabled); Spacer(); Button("Done") { model.sheet = nil }.buttonStyle(QuietButton()).keyboardShortcut(.defaultAction) }
        }.padding(26).frame(width: 440).background(Tone.paper).foregroundStyle(Tone.ink)
    }
    /// "Alpha 1 (0.1.0)", so a bug report can name the build.
    private static var version: String {
        func info(_ k: String) -> String { Bundle.main.object(forInfoDictionaryKey: k) as? String ?? "development" }
        return "\(info("ClearstageRelease")) (\(info("CFBundleShortVersionString")))"
    }
    private func key(_ t: String, _ k: String) -> some View { HStack { Text(t).font(.system(size: 13)); Spacer(); Text(k).font(.system(size: 13, weight: .medium)).foregroundStyle(Tone.ink2) } }
}

struct InterruptedView: View {
    let model: AppModel
    let session: StageSession
    var body: some View {
        ZStack {
            Tone.paper
            VStack(alignment: .leading, spacing: 18) {
                Mark().frame(width: 40, height: 40)
                Text("“\(session.scene.name)” was interrupted").font(.system(size: 30, weight: .semibold)).tracking(-0.6)
                Text("Clearstage stopped before it could put your workspace back. It kept a record of every change, so it can finish now.").font(.system(size: 15)).foregroundStyle(Tone.ink2).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(open.prefix(6)) { e in HStack(spacing: 10) { Image(systemName: e.change.symbol).foregroundStyle(Tone.ink2).frame(width: 20); Text(e.change.summary) }.font(.system(size: 14)) }
                    if open.count > 6 { Text("and \(open.count - 6) more").font(.system(size: 14)).foregroundStyle(Tone.ink2) }
                }.padding(.vertical, 4)
                HStack(spacing: 14) {
                    Button("Restore my workspace") { Task { await model.recover() } }.buttonStyle(PrimaryButton()).frame(width: 240).keyboardShortcut(.defaultAction)
                    Button("Leave things as they are") { model.dismissInterrupted() }.buttonStyle(QuietButton())
                }
            }.frame(width: 480, alignment: .leading)
        }.accessibilityAddTraits(.isModal)
    }
    /// The backdrop and the awake assertion ended with the old process, so only list what is still changed.
    private var open: [JournalEntry] {
        session.entries.filter { e in
            guard e.state == .applied || e.state == .intended else { return false }
            switch e.change { case .coveredDesktop, .keptAwake: return false; default: return true }
        }
    }
}

/// Wraps its children onto new lines.
struct FlowRow: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? 500, subviews, nil) }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { _ = place(b.width, subviews, b.origin) }
    private func place(_ width: CGFloat, _ s: Subviews, _ o: CGPoint?) -> CGSize {
        var x: CGFloat = 0, y: CGFloat = 0, h: CGFloat = 0
        for v in s {
            let z = v.sizeThatFits(.unspecified)
            if x > 0, x + z.width > width { x = 0; y += h + spacing; h = 0 }
            if let o { v.place(at: CGPoint(x: o.x + x, y: o.y + y), proposal: .unspecified) }
            x += z.width + spacing; h = max(h, z.height)
        }
        return CGSize(width: width, height: y + h)
    }
}
