// Simple icons for the stand-in apps. Usage: swift make-fixture-icons.swift <outdir>
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1]); try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (k, sym, a) in [("budget", "tablecells", 0x3E7D5A), ("notes", "pencil", 0xD9A62E), ("mail", "envelope.fill", 0x3F7FC4), ("roadmap", "chart.bar.doc.horizontal.fill", 0x34627A), ("chat", "bubble.left.and.bubble.right.fill", 0x7A6AA8)] {
    let set = FileManager.default.temporaryDirectory.appendingPathComponent("\(k).iconset"); try? FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    for (n, px) in [("128x128", 128), ("128x128@2x", 256), ("256x256@2x", 512), ("32x32", 32), ("32x32@2x", 64)] {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let p = CGFloat(px), r = CGRect(x: p * 0.1, y: p * 0.1, width: p * 0.8, height: p * 0.8)
        NSColor(srgbRed: CGFloat(a >> 16 & 255) / 255, green: CGFloat(a >> 8 & 255) / 255, blue: CGFloat(a & 255) / 255, alpha: 1).setFill()
        NSBezierPath(roundedRect: r, xRadius: p * 0.18, yRadius: p * 0.18).fill()
        let img = NSImage(systemSymbolName: sym, accessibilityDescription: nil)!.withSymbolConfiguration(.init(pointSize: p * 0.36, weight: .semibold).applying(.init(paletteColors: [.white])))!
        let s = img.size; img.draw(in: CGRect(x: (p - s.width) / 2, y: (p - s.height) / 2, width: s.width, height: s.height))
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent("icon_\(n).png"))
    }
    let t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil"); t.arguments = ["-c", "icns", set.path, "-o", out.appendingPathComponent("\(k).icns").path]; try t.run(); t.waitUntilExit()
}
