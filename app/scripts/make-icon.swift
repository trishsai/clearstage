// Draws the Clearstage app icon at every size and writes an .iconset folder.
// Usage: swift make-icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
func rgb(_ h: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
}

func draw(_ px: Int, tile: Bool = true) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px) / 1024
    c.scaleBy(x: s, y: s)
    // Apple's macOS grid: an 824pt tile inside 1024 with a soft contact shadow.
    let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let path = CGPath(roundedRect: rect, cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 24 * s, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    c.addPath(path); c.setFillColor(rgb(0xF4F2EC).cgColor); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(path); c.clip()
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [rgb(0xFFFEFB).cgColor, rgb(0xDDE4EA).cgColor] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(g, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    c.restoreGState()
    // The mark, on a 24-unit grid with y flipped.
    let u: CGFloat = 25
    c.translateBy(x: 512 - 12.05 * u, y: 512 + 12 * u); c.scaleBy(x: u, y: -u)
    let frame = CGMutablePath()
    frame.move(to: CGPoint(x: 14.4, y: 3.5))
    frame.addLine(to: CGPoint(x: 6.6, y: 3.5))
    frame.addArc(tangent1End: CGPoint(x: 2.7, y: 3.5), tangent2End: CGPoint(x: 2.7, y: 7.4), radius: 3.9)
    frame.addLine(to: CGPoint(x: 2.7, y: 16.6))
    frame.addArc(tangent1End: CGPoint(x: 2.7, y: 20.5), tangent2End: CGPoint(x: 6.6, y: 20.5), radius: 3.9)
    frame.addLine(to: CGPoint(x: 14.4, y: 20.5))
    c.setStrokeColor(rgb(0x1B2127).cgColor); c.setLineWidth(2.3); c.setLineCap(.round)
    c.addPath(frame); c.strokePath()
    let block = CGPath(roundedRect: CGRect(x: 7.4, y: 7.6, width: 14, height: 8.8), cornerWidth: 2.2, cornerHeight: 2.2, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -8 * s), blur: 18 * s, color: rgb(0x173A2F).withAlphaComponent(0.35).cgColor)
    c.addPath(block); c.setFillColor(rgb(0x2F6B57).cgColor); c.fillPath()
    c.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try draw(px).write(to: out.appendingPathComponent("icon_\(name).png"))
}
