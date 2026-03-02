import AppKit
import ScreenCaptureKit

/// Does this Mac leave a window marked "do not share" out of a screen capture? Look and see.
@MainActor
public enum CaptureExclusion {
    public enum Result: Equatable, Sendable {
        case excluded
        case visible
        case unknown(String)
    }

    public static func probe() async -> Result {
        guard CGPreflightScreenCaptureAccess() else { return .unknown("Screen Recording access is needed to check this.") }
        guard let screen = NSScreen.main else { return .unknown("No display was found.") }
        _ = NSApplication.shared

        // The magenta square is the test. The green one is a control: if it is missing too,
        // the capture did not see our windows at all and says nothing about exclusion.
        let origin = CGPoint(x: screen.visibleFrame.minX + 16, y: screen.visibleFrame.minY + 16)
        let control = swatch(.init(srgbRed: 0, green: 1, blue: 0, alpha: 1), at: origin, sharing: .readOnly)
        let hidden = swatch(.init(srgbRed: 1, green: 0, blue: 1, alpha: 1),
                            at: CGPoint(x: origin.x + 48, y: origin.y), sharing: .none)
        defer {
            control.close()
            hidden.close()
        }
        do {
            try await Task.sleep(nanoseconds: 350_000_000)
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == number }) else {
                return .unknown("The display could not be captured.")
            }
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = CGRect(x: origin.x - screen.frame.minX,
                                              y: screen.frame.maxY - origin.y - 40, width: 88, height: 40)
            configuration.width = 88
            configuration.height = 40
            configuration.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: configuration)
            return verdict(for: image)
        } catch {
            return .unknown(error.localizedDescription)
        }
    }

    private static func swatch(_ color: NSColor, at origin: CGPoint, sharing: NSWindow.SharingType) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: origin, size: CGSize(width: 40, height: 40)),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.sharingType = sharing
        window.backgroundColor = color
        window.level = .screenSaver
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.orderFrontRegardless()
        return window
    }

    /// Reads an 88 x 40 capture: control on the left, the excluded window on the right.
    static func verdict(for image: CGImage) -> Result {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn, width >= 80, height >= 32 else { return .unknown("The capture was empty.") }

        // Loose thresholds: wide-gamut displays shift pure colours a long way.
        func share(_ columns: Range<Int>, _ matches: (UInt8, UInt8, UInt8) -> Bool) -> Double {
            var hits = 0
            for y in height / 4..<height * 3 / 4 {
                for x in columns {
                    let i = (y * width + x) * 4
                    if matches(pixels[i], pixels[i + 1], pixels[i + 2]) { hits += 1 }
                }
            }
            return Double(hits) / Double(columns.count * (height * 3 / 4 - height / 4))
        }
        let green = share(width / 8..<width * 3 / 8) { r, g, b in g > 180 && r < 150 && b < 150 }
        let magenta = share(width * 5 / 8..<width * 7 / 8) { r, g, b in r > 180 && b > 180 && g < 120 }
        guard green > 0.6 else { return .unknown("The test windows did not appear in the capture.") }
        return magenta > 0.3 ? .visible : .excluded
    }
}
