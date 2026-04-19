// Stand-in apps for tests and the demo recording. One binary, bundled several
// times with a different FixtureKind, so Clearstage has real windows to hide,
// move and restore without touching anything personal. Never shipped.
import AppKit
import SwiftUI

let kind = (Bundle.main.object(forInfoDictionaryKey: "FixtureKind") as? String) ?? "roadmap"
let app = NSApplication.shared
app.setActivationPolicy(kind == "desktop" ? .accessory : .regular)

struct Spec { var title: String; var frame: CGRect; var view: AnyView }

func rgb(_ h: UInt32) -> Color {
    Color(.sRGB, red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255)
}
let ink = rgb(0x22272E), soft = rgb(0x6B7480), line = rgb(0xE4E6E9)

// MARK: Roadmap, the window being presented

struct Roadmap: View {
    let rows: [(String, String, Double, Double, UInt32)] = [
        ("Checkout redesign", "Priya", 0.02, 0.36, 0x34627A), ("Offline orders", "Tomasz", 0.18, 0.42, 0x34627A),
        ("Returns portal", "Lena", 0.40, 0.34, 0xC27A4A), ("Warehouse sync", "Kofi", 0.08, 0.24, 0x7C8894),
        ("Loyalty pilot", "Priya", 0.62, 0.34, 0xC27A4A),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("First-half roadmap").font(.system(size: 30, weight: .bold)).tracking(-0.6)
                Spacer()
                Text("Northwind Goods").foregroundStyle(soft)
            }
            Text("Five projects, two releases. Checkout ships before the spring sale.").foregroundStyle(soft).padding(.top, 4)
            GeometryReader { g in
                let label: CGFloat = 170, w = g.size.width - label
                ForEach(Array(["Jan", "Feb", "Mar", "Apr", "May", "Jun"].enumerated()), id: \.offset) { i, m in
                    let x = label + w * CGFloat(i) / 6
                    Text(m).font(.system(size: 12, weight: .medium)).foregroundStyle(soft).position(x: x + 16, y: 8)
                    Rectangle().fill(line).frame(width: 1, height: g.size.height - 24).position(x: x, y: g.size.height / 2 + 12)
                }
                Rectangle().fill(rgb(0xB3452F)).frame(width: 1.5, height: g.size.height - 24)
                    .position(x: label + w * 0.21, y: g.size.height / 2 + 12)
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    let y = 52 + (g.size.height - 70) * CGFloat(i) / 5
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.0).font(.system(size: 14, weight: .semibold)); Text(r.1).font(.system(size: 12)).foregroundStyle(soft)
                    }.frame(width: label - 12, alignment: .leading).position(x: (label - 12) / 2, y: y)
                    RoundedRectangle(cornerRadius: 7).fill(rgb(r.4)).frame(width: w * r.3, height: 30)
                        .position(x: label + w * (r.2 + r.3 / 2), y: y)
                }
            }.padding(.top, 26)
        }.padding(32).foregroundStyle(ink).background(.white)
    }
}

// MARK: The clutter

struct Chat: View {
    let m: [(String, String, Bool)] = [
        ("Maya", "are you still up for dinner friday?", false), ("Me", "yes! somewhere quiet please", true),
        ("Maya", "ok but do NOT tell Sam about the surprise", false), ("Me", "my lips are sealed", true),
        ("Maya", "also you still owe me for the tickets lol", false),
    ]
    var body: some View {
        VStack(spacing: 9) {
            Text("Maya").font(.system(size: 13, weight: .semibold)).padding(.bottom, 6)
            ForEach(Array(m.enumerated()), id: \.offset) { _, x in
                HStack { if x.2 { Spacer(minLength: 40) }
                    Text(x.1).font(.system(size: 13)).padding(.horizontal, 12).padding(.vertical, 8)
                        .background(x.2 ? rgb(0x3D7BD9) : rgb(0xECEEF1), in: RoundedRectangle(cornerRadius: 15))
                        .foregroundStyle(x.2 ? .white : ink)
                    if !x.2 { Spacer(minLength: 40) } }
            }
            Spacer()
            RoundedRectangle(cornerRadius: 14).stroke(line).frame(height: 30)
                .overlay(alignment: .leading) { Text("Message").font(.system(size: 13)).foregroundStyle(soft).padding(.leading, 12) }
        }.padding(16).background(.white)
    }
}
struct Notes: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Don't forget").font(.system(size: 21, weight: .bold))
            ForEach(["Dentist, reschedule AGAIN", "Gift for Sam (hide the receipt)", "Ask for a raise? Talk to Dana first", "Cancel the gym", "Wifi password is on the fridge"], id: \.self) { t in
                HStack(alignment: .top, spacing: 9) { Circle().stroke(rgb(0xB9994A), lineWidth: 1.5).frame(width: 14, height: 14).padding(.top, 2); Text(t).font(.system(size: 14)) }
            }
            Spacer()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(22).foregroundStyle(ink).background(rgb(0xFFF8E3))
    }
}
struct Budget: View {
    let r = [("Rent", "1,840.00", "1,840.00"), ("Groceries", "520.00", "611.38"), ("Transit", "128.00", "96.50"), ("Eating out", "200.00", "347.12"), ("Savings", "600.00", "250.00"), ("Pet insurance", "44.00", "44.00"), ("Subscriptions", "60.00", "92.94"), ("Travel", "300.00", "0.00")]
    var body: some View {
        VStack(spacing: 0) {
            row("Category", "Planned", "Actual", head: true)
            ForEach(Array(r.enumerated()), id: \.offset) { _, x in row(x.0, x.1, x.2, head: false) }
            Spacer(minLength: 0)
        }.background(.white)
    }
    func row(_ a: String, _ b: String, _ c: String, head: Bool) -> some View {
        HStack { Text(a).frame(maxWidth: .infinity, alignment: .leading); Text(b).frame(width: 100, alignment: .trailing); Text(c).frame(width: 100, alignment: .trailing) }
            .font(.system(size: 13, weight: head ? .semibold : .regular).monospacedDigit())
            .padding(.horizontal, 16).frame(height: 31).background(head ? rgb(0xE8F0EA) : .white)
            .overlay(alignment: .bottom) { line.frame(height: 1) }.foregroundStyle(ink)
    }
}
struct Mail: View {
    let r = [("Dana Whitfield", "Your review is on Tuesday", "Before we meet, please fill in the self"), ("City Clinic", "Results are ready to view", "Sign in to the patient portal to see"), ("Landlord", "Re: Re: Re: the boiler", "As I said in my last message, the engineer"), ("Runner's Weekly", "Your 10K plan, week 4", "This week we add one long, easy run"), ("Sam", "what are you hiding from me", "Maya is being very strange about Friday")]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(r.enumerated()), id: \.offset) { i, x in
                VStack(alignment: .leading, spacing: 2) {
                    HStack { Text(x.0).font(.system(size: 14, weight: .semibold)); Spacer(); Text("\(9 + i):\(12 + i * 9)").font(.system(size: 12)).foregroundStyle(soft) }
                    Text(x.1).font(.system(size: 13)); Text(x.2).font(.system(size: 13)).foregroundStyle(soft).lineLimit(1)
                }.padding(.horizontal, 16).padding(.vertical, 10).background(i == 0 ? rgb(0xE6EEF8) : .white)
                    .overlay(alignment: .bottom) { line.frame(height: 1) }
            }
            Spacer(minLength: 0)
        }.foregroundStyle(ink).background(.white)
    }
}
struct Desktop: View {
    let files = ["Screenshot 41", "Screenshot 42", "untitled folder", "resume FINAL v3", "taxes", "IMG_2210", "budget old", "Screenshot 43", "flight.pdf", "dont delete"]
    var body: some View {
        ZStack(alignment: .topTrailing) {
            LinearGradient(colors: [rgb(0x8FA9B8), rgb(0xC9C3AE), rgb(0x9A8F6F)], startPoint: .top, endPoint: .bottom)
            hills
            HStack(alignment: .top, spacing: 26) {
                ForEach([Array(files[7...]), Array(files[0..<7])], id: \.self) { col in
                    VStack(spacing: 22) { ForEach(col, id: \.self) { icon($0) } }
                }
            }.padding(.top, 52).padding(.trailing, 20)
        }
    }
    // Separate pieces with stated types: as one expression this was too slow to type-check on Intel.
    private var hills: some View {
        Canvas { c, s in
            let colors: [UInt32] = [0x7E9486, 0x64806F, 0x486657]
            for (n, color) in colors.enumerated() {
                let i = Double(n)
                let base: Double = s.height * (0.55 + 0.15 * i)
                var p = Path(); p.move(to: CGPoint(x: 0, y: s.height))
                for x: Double in stride(from: 0.0, through: s.width + 12, by: 12) {
                    let long: Double = sin(x / (230 - i * 40) + i * 2) * 46
                    let short: Double = sin(x / 90 + i) * 12
                    p.addLine(to: CGPoint(x: x, y: base + long + short))
                }
                p.addLine(to: CGPoint(x: s.width, y: s.height)); c.fill(p, with: .color(rgb(color)))
            }
        }
    }
    private func icon(_ name: String) -> some View {
        let folder: Bool = name.contains("folder") || name == "taxes"
        let picture: Bool = name.contains("Screenshot") || name.contains("IMG")
        return VStack(spacing: 5) {
            RoundedRectangle(cornerRadius: folder ? 8 : 3).fill(folder ? rgb(0x79B4E0) : Color.white)
                .frame(width: picture ? 58 : 42, height: folder ? 40 : 46)
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 2, y: 1)
        }.frame(width: 104)
    }
}

let screen = NSScreen.main!.frame
let specs: [String: [Spec]] = [
    "roadmap": [Spec(title: "First-half roadmap", frame: CGRect(x: 430, y: 214, width: 800, height: 530), view: AnyView(Roadmap()))],
    "chat": [Spec(title: "Maya", frame: CGRect(x: 1006, y: 372, width: 300, height: 400), view: AnyView(Chat()))],
    "notes": [Spec(title: "Don't forget", frame: CGRect(x: 96, y: 100, width: 330, height: 300), view: AnyView(Notes()))],
    "budget": [Spec(title: "Household budget", frame: CGRect(x: 150, y: 480, width: 520, height: 330), view: AnyView(Budget()))],
    "mail": [Spec(title: "Inbox", frame: CGRect(x: 640, y: 70, width: 420, height: 380), view: AnyView(Mail()))],
    "desktop": [Spec(title: "Desktop", frame: screen, view: AnyView(Desktop()))],
]

final class Delegate: NSObject, NSApplicationDelegate {
    var windows: [NSWindow] = []
    func applicationDidFinishLaunching(_ n: Notification) {
        var all = specs[kind] ?? []
        // FIXTURE_EXTRA=1 adds a second window, to test minimising siblings.
        if ProcessInfo.processInfo.environment["FIXTURE_EXTRA"] != nil { all.append(Spec(title: "Rejected ideas", frame: CGRect(x: 60, y: 420, width: 360, height: 260), view: AnyView(Notes()))) }
        for s in all {
            let f = CGRect(x: s.frame.minX, y: NSScreen.screens[0].frame.height - s.frame.maxY, width: s.frame.width, height: s.frame.height)
            let w = NSWindow(contentRect: f, styleMask: kind == "desktop" ? .borderless : [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = s.title; w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua)
            w.contentView = NSHostingView(rootView: s.view.frame(maxWidth: .infinity, maxHeight: .infinity))
            w.setFrame(f, display: true)
            if kind == "desktop" {
                w.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 1); w.ignoresMouseEvents = true
                w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            }
            w.orderFrontRegardless(); windows.append(w)
        }
        // FIXTURE_SNAPSHOT=<file.png>: draw our own window to a file and quit. Needs no permission.
        if let out = ProcessInfo.processInfo.environment["FIXTURE_SNAPSHOT"], let v = windows.first?.contentView?.superview {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out)); exit(0)
            }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}
let delegate = Delegate()
app.delegate = delegate
app.run()
