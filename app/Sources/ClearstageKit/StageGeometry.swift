import CoreGraphics
import Foundation

public enum StageGeometry {
    static let centeredScale: CGFloat = 0.82
    static let sideBySideGap: CGFloat = 8

    /// Where each arranged window goes. The first window is the primary one and picks the display.
    public static func frames(for layout: StageLayout, windows: [WindowInfo],
                              displays: [DisplayInfo]) -> [CGWindowID: CGRect] {
        guard let primary = windows.first else { return [:] }
        if layout == .keep {
            return Dictionary(windows.map { ($0.id, $0.frame) }, uniquingKeysWith: { a, _ in a })
        }
        guard let display = display(for: primary.frame, in: displays) else { return [:] }
        let area = display.visibleFrame
        switch layout {
        case .keep: return [:]
        case .centered: return [primary.id: centered(in: area)]
        case .fill: return [primary.id: area.integral]
        case .widescreen: return [primary.id: widescreen(in: area)]
        case .sideBySide:
            guard windows.count > 1 else { return [primary.id: centered(in: area)] }
            let width = ((area.width - sideBySideGap) / 2).rounded(.down)
            return [
                primary.id: CGRect(x: area.minX, y: area.minY, width: width, height: area.height),
                windows[1].id: CGRect(x: area.maxX - width, y: area.minY, width: width, height: area.height),
            ]
        }
    }

    /// The display holding most of the frame, else the main one.
    static func display(for frame: CGRect, in displays: [DisplayInfo]) -> DisplayInfo? {
        func overlap(_ d: DisplayInfo) -> CGFloat {
            let r = d.frame.intersection(frame)
            return r.isNull ? 0 : r.width * r.height
        }
        if let best = displays.max(by: { overlap($0) < overlap($1) }), overlap(best) > 0 { return best }
        return displays.first(where: \.isMain) ?? displays.first
    }

    private static func centre(_ size: CGSize, in area: CGRect) -> CGRect {
        CGRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(),
               width: size.width, height: size.height)
    }

    private static func centered(in area: CGRect) -> CGRect {
        centre(CGSize(width: (area.width * centeredScale).rounded(),
                      height: (area.height * centeredScale).rounded()), in: area)
    }

    private static func widescreen(in area: CGRect) -> CGRect {
        // Whole multiples of 16 x 9 keep the ratio exact.
        let unit = min(area.width / 16, area.height / 9).rounded(.down)
        return centre(CGSize(width: unit * 16, height: unit * 9), in: area)
    }
}

extension CGRect {
    func isClose(to other: CGRect, within tolerance: CGFloat = 2) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance
            && abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }
}
