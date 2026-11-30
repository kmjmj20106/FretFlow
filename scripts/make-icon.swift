import AppKit
import Foundation

let destination = CommandLine.arguments[1]
let iconset = URL(fileURLWithPath: destination).appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let transform = NSAffineTransform(); transform.scale(by: Double(pixels) / 1024); transform.concat()
        let background = NSBezierPath(roundedRect: NSRect(x: 55, y: 55, width: 914, height: 914), xRadius: 210, yRadius: 210)
        NSColor(srgbRed: 0.075, green: 0.12, blue: 0.085, alpha: 1).setFill(); background.fill()
        NSColor(srgbRed: 0.84, green: 0.96, blue: 0.64, alpha: 0.23).setStroke()
        for x in stride(from: 280, through: 745, by: 155) {
            let path = NSBezierPath(); path.move(to: .init(x: x, y: 260)); path.line(to: .init(x: x, y: 765)); path.lineWidth = 13; path.stroke()
        }
        for y in [320, 480, 640, 760] {
            let path = NSBezierPath(); path.move(to: .init(x: 260, y: y)); path.line(to: .init(x: 765, y: y)); path.lineWidth = y == 760 ? 21 : 7; path.stroke()
        }
        NSColor(srgbRed: 0.84, green: 0.96, blue: 0.64, alpha: 1).setFill()
        for point in [NSPoint(x: 280, y: 400), NSPoint(x: 435, y: 560), NSPoint(x: 590, y: 700)] {
            NSBezierPath(ovalIn: NSRect(x: point.x - 54, y: point.y - 54, width: 108, height: 108)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
    }
}
