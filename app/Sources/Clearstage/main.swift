import AppKit
import Carbon.HIToolbox
import ClearstageKit
import SwiftUI

Guardian.runIfRequested(CommandLine.arguments) // exits here when started as the helper

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let model = AppModel()
    lazy var live = LiveController(model: model)
    private let keys = HotKeys()
    private(set) var window: NSWindow!
    private var item: NSStatusItem!
    private var windowWasOpen = false

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.mainMenu = makeMenu()
        Appearance.apply()
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1020, height: 700), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Clearstage"; window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.toolbar = NSToolbar(); window.toolbarStyle = .unified // centres the window buttons on the scene bar
        window.isReleasedWhenClosed = false; window.backgroundColor = NSColor(Tone.paper); window.delegate = self
        window.contentView = NSHostingView(rootView: MainView(model: model).ignoresSafeArea())
        window.contentMinSize = CGSize(width: 940, height: 640); window.setContentSize(CGSize(width: 1020, height: 700)); window.center()
        window.setFrameAutosaveName("main")

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Mark.menuBarImage(live: false)
        let m = NSMenu(); m.delegate = self; item.menu = m

        model.onPhase = { [weak self] in self?.phaseChanged($0, from: $1) }
        let mods = UInt32(controlKey | optionKey | cmdKey)
        let ok = [keys.register(id: 1, keyCode: UInt32(kVK_ANSI_P), modifiers: mods) { [weak self] in self?.prepare() },
                  keys.register(id: 2, keyCode: UInt32(kVK_ANSI_R), modifiers: mods) { [weak self] in self?.restore() }]
        if ok.contains(false) { model.errorText = "Another app already uses ⌃⌥⌘P or ⌃⌥⌘R, so that shortcut is off." }
        showWindow()
        #if LAB
        Lab.runIfRequested(self)
        #endif
    }

    // MARK: Phases

    private func phaseChanged(_ p: AppModel.Phase, from old: AppModel.Phase) {
        switch p {
        case .preparing:
            windowWasOpen = window.isVisible && !window.isMiniaturized
            Guardian.start(watching: getpid(), appURL: Bundle.main.bundleURL)
            model.stopWatching(); window.orderOut(nil); live.showPill()
        case .live:
            item.button?.image = Mark.menuBarImage(live: true)
            if model.session?.scene.showNotes == true { live.showNotes() }
        case .restoring: live.hideNotes(); if old == .preflight { live.showPill() }
        case .preflight:
            item.button?.image = Mark.menuBarImage(live: false)
            live.hidePill(); live.hideNotes()
            // The Clearstage window was part of the workspace, so it returns too.
            if windowWasOpen || model.receipt?.isComplete == false || model.errorText != nil { showWindow() }
        }
    }
    func showWindow() {
        window.makeKeyAndOrderFront(nil); NSApp.activate(); model.startWatching()
    }
    @objc func prepare() { Task { if model.phase == .preflight { await model.prepare() } } }
    @objc func restore() { Task { await model.restore() } }
    @objc func open() { if model.phase == .preflight { showWindow() } else { live.showPill() } }
    @objc private func pickScene(_ i: NSMenuItem) { if let id = i.representedObject as? UUID { model.sceneID = id; showWindow() } }
    @objc private func notes() { live.showNotes() }
    @objc private func appSettings() { open(); model.sheet = .settings }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ t: String, _ a: Selector?, _ k: String = "", mods: NSEvent.ModifierFlags = [.control, .option, .command]) {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; i.target = self; m.addItem(i)
        }
        if model.phase == .live {
            add("Restore workspace", #selector(restore), "r"); add("Speaker notes", #selector(notes))
        } else {
            add("Prepare \(model.scene.name)", #selector(prepare), "p"); m.addItem(.separator())
            for s in model.scenes {
                let i = NSMenuItem(title: s.name, action: #selector(pickScene), keyEquivalent: ""); i.target = self; i.representedObject = s.id; i.state = s.id == model.sceneID ? .on : .off; m.addItem(i)
            }
            m.addItem(.separator()); add("Open Clearstage", #selector(open))
        }
        m.addItem(.separator()); m.addItem(NSMenuItem(title: "Quit Clearstage", action: #selector(NSApplication.terminate), keyEquivalent: "q"))
    }

    // MARK: Lifecycle

    func windowWillClose(_ n: Notification) { model.stopWatching() }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows v: Bool) -> Bool { open(); return false }
    /// Quitting while live restores first.
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        guard model.phase == .live else { return .terminateNow }
        Task { await model.restore(); NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    private func makeMenu() -> NSMenu {
        let main = NSMenu()
        func sub(_ t: String, _ items: [NSMenuItem]) { let i = NSMenuItem(); let m = NSMenu(title: t); items.forEach(m.addItem); i.submenu = m; main.addItem(i) }
        func it(_ t: String, _ a: Selector, _ k: String = "", _ target: AnyObject? = nil) -> NSMenuItem { let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.target = target; return i }
        sub("Clearstage", [it("About Clearstage", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(), it("Settings…", #selector(appSettings), ",", self), .separator(), it("Hide Clearstage", #selector(NSApplication.hide(_:)), "h"), it("Quit Clearstage", #selector(NSApplication.terminate(_:)), "q")])
        sub("Edit", [it("Undo", Selector(("undo:")), "z"), it("Redo", Selector(("redo:")), "Z"), .separator(), it("Cut", #selector(NSText.cut(_:)), "x"), it("Copy", #selector(NSText.copy(_:)), "c"), it("Paste", #selector(NSText.paste(_:)), "v"), it("Select All", #selector(NSText.selectAll(_:)), "a")])
        sub("Window", [it("Close", #selector(NSWindow.performClose(_:)), "w"), it("Minimise", #selector(NSWindow.performMiniaturize(_:)), "m"), it("Open Clearstage", #selector(open), "0", self)])
        return main
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
