import AppKit
import ClearstageKit
import SwiftUI

/// Every colour in the app, by role. Neutrals do the work; green means ready or
/// live, ochre means attention, and nothing else is coloured.
enum Tone {
    static let paper = dynamic(0xFAF8F4, 0x181B1F)
    static let raised = dynamic(0xFFFFFF, 0x22262B)
    static let mist = dynamic(0xDFE6EB, 0x2A3038)
    static let mistDeep = dynamic(0xC6D1DA, 0x3A434D)
    static let ink = dynamic(0x1B2127, 0xF1EFEA)
    static let ink2 = dynamic(0x56616C, 0xA9B3BD)
    static let hairline = dynamic(0x1B2127, 0xFFFFFF, 0.10, 0.12)
    static let ready = dynamic(0x2F6B57, 0x69AE95)
    static let readyFill = dynamic(0x2F6B57, 0x3A7F69)
    static let attention = dynamic(0x94570C, 0xE0A458)
    /// The live control keeps one look in both modes: it floats over anything.
    static let pill = Color(hex: 0x1B2127)
    static let pillText = Color(hex: 0xF4F2EC)
    static let pillSoft = Color(hex: 0xA9B3BD)
    static let pillReady = Color(hex: 0x74BCA2)

    static func backdrop(_ t: BackdropTone) -> (Color, Color) {
        switch t {
        case .mist: (Color(hex: 0xD3DCE3), Color(hex: 0xBAC7D1))
        case .paper: (Color(hex: 0xF3F0E9), Color(hex: 0xE4DFD4))
        case .ink: (Color(hex: 0x272E36), Color(hex: 0x191E23))
        }
    }

    private static func dynamic(_ l: UInt32, _ d: UInt32, _ la: Double = 1, _ da: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { ap in
            ap.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: d, alpha: da) : NSColor(hex: l, alpha: la)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
}
extension Color { init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) } }

/// Warm white is the look Clearstage was drawn for, so it is the default.
enum Appearance: String, CaseIterable {
    case light, dark, system
    static let key = "appearance"
    static var current: Appearance { UserDefaults.standard.string(forKey: key).flatMap(Self.init) ?? .light }
    var name: String { switch self { case .light: "Warm white"; case .dark: "Dark"; case .system: "Match macOS" } }
    @MainActor static func apply() {
        switch current { case .light: NSApp.appearance = NSAppearance(named: .aqua); case .dark: NSApp.appearance = NSAppearance(named: .darkAqua); case .system: NSApp.appearance = nil }
    }
}

/// The same check mark the preflight list uses.
struct CheckStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 9) {
                Image(systemName: configuration.isOn ? "checkmark.circle.fill" : "circle").font(.system(size: 16)).foregroundStyle(configuration.isOn ? Tone.ready : Tone.ink2)
                configuration.label
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

/// Four text sizes, each with one job.
extension Font {
    static let headline1 = Font.system(size: 27, weight: .semibold)
    static let section = Font.system(size: 13, weight: .semibold)
    static let row = Font.system(size: 14, weight: .medium)
    static let small = Font.system(size: 12)
}

enum Motion {
    /// Critically damped: windows settle, they do not bounce.
    static let settle = Animation.spring(response: 0.42, dampingFraction: 1)
    static let quick = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.2)
    @MainActor static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// With Reduce Motion the same change happens as a short fade, without travel.
    @MainActor static func settling() -> Animation { reduced ? .easeOut(duration: 0.15) : settle }
}

/// The Clearstage mark: an open frame and the window that settles into it.
struct Mark: View {
    var seated: CGFloat = 0 // 0 idle, 1 live: the window sits fully inside the frame
    var frame: Color = Tone.ink
    var window: Color = Tone.ready
    var body: some View {
        GeometryReader { g in
            let u = g.size.width / 24
            ZStack(alignment: .topLeading) {
                FrameShape().stroke(frame, style: StrokeStyle(lineWidth: 2.3 * u, lineCap: .round))
                RoundedRectangle(cornerRadius: 2.2 * u).fill(window)
                    .frame(width: (14 - 2 * seated) * u, height: 8.8 * u).offset(x: 7.4 * u, y: 7.6 * u)
            }
        }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
    struct FrameShape: Shape {
        func path(in r: CGRect) -> Path {
            let u = r.width / 24
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * u, y: y * u) }
            var q = Path()
            q.move(to: p(14.4, 3.5)); q.addLine(to: p(6.6, 3.5))
            q.addArc(tangent1End: p(2.7, 3.5), tangent2End: p(2.7, 7.4), radius: 3.9 * u)
            q.addLine(to: p(2.7, 16.6))
            q.addArc(tangent1End: p(2.7, 20.5), tangent2End: p(6.6, 20.5), radius: 3.9 * u)
            q.addLine(to: p(14.4, 20.5))
            return q
        }
    }
    /// Menu bar template image. Idle: outline window. Live: solid, seated window.
    static func menuBarImage(live: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { r in
            let u = r.width / 24, c = NSGraphicsContext.current!.cgContext
            c.addPath(FrameShape().path(in: r).cgPath); c.setLineWidth(2.3 * u); c.setLineCap(.round); c.setStrokeColor(.black); c.strokePath()
            if live {
                c.addPath(CGPath(roundedRect: CGRect(x: 7.4 * u, y: 7.6 * u, width: 14 * u, height: 8.8 * u), cornerWidth: 2.2 * u, cornerHeight: 2.2 * u, transform: nil)); c.fillPath()
            } else {
                c.addPath(CGPath(roundedRect: CGRect(x: 8.4 * u, y: 8.6 * u, width: 12 * u, height: 6.8 * u), cornerWidth: 1.6 * u, cornerHeight: 1.6 * u, transform: nil))
                c.setLineWidth(1.9 * u); c.strokePath()
            }
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = live ? "Clearstage, scene live" : "Clearstage"
        return img
    }
}

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 16, weight: .semibold)).foregroundStyle(enabled ? Color.white : Tone.ink2)
            .frame(maxWidth: .infinity).frame(height: 48).padding(.horizontal, 16)
            .background(enabled ? Tone.readyFill : Tone.mist, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .brightness(configuration.isPressed ? -0.05 : hover && enabled ? 0.03 : 0)
            .scaleEffect(configuration.isPressed && !Motion.reduced ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { hover = $0 }
    }
}
struct QuietButton: ButtonStyle {
    var tint: Color = Tone.ink
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .medium)).foregroundStyle(tint)
            .padding(.horizontal, 11).frame(minHeight: 28)
            .background(Tone.ink.opacity(configuration.isPressed ? 0.12 : hover ? 0.09 : 0.055), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle()).onHover { hover = $0 }
    }
}

struct AppIcon: View {
    var pid: pid_t
    var size: CGFloat
    var body: some View {
        if let i = NSRunningApplication(processIdentifier: pid)?.icon {
            Image(nsImage: i).resizable().frame(width: size, height: size).accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: size * 0.22).fill(Tone.mistDeep).frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}
