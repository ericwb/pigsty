// Draws the app icon: a pig's face on a pink tile.
// Usage: swift scripts/make-icon.swift <output.iconset>
import AppKit

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

/// Drawn on a 1024-point canvas, y up, with macOS's standard margins.
func draw() {
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: color(0xFFD9E2), ending: color(0xF48FAE))!.draw(in: tile, angle: -90)

    func oval(_ cx: CGFloat, _ cy: CGFloat, _ w: CGFloat, _ h: CGFloat, _ hex: Int) {
        color(hex).setFill()
        NSBezierPath(ovalIn: NSRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)).fill()
    }
    // One ear, then its mirror image.
    for side: CGFloat in [-1, 1] {
        func ear(_ scale: CGFloat, _ hex: Int) {
            let c = NSPoint(x: 512 + side * 225, y: 690)
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: c.x + side * x * scale, y: c.y + y * scale) }
            let path = NSBezierPath()
            path.move(to: p(-120, 30))
            path.curve(to: p(85, 125), controlPoint1: p(-50, 110), controlPoint2: p(30, 140))
            path.curve(to: p(65, -110), controlPoint1: p(125, 60), controlPoint2: p(115, -40))
            path.close()
            color(hex).setFill()
            path.fill()
        }
        ear(1, 0xE8628C)
        ear(0.58, 0xC94873)
    }
    oval(512, 500, 620, 560, 0xFF9DBA)
    for side: CGFloat in [-1, 1] {
        oval(512 + side * 150, 590, 62, 74, 0x4A1F2E)
        oval(512 + side * 150 + 12, 608, 20, 22, 0xFFFFFF)
    }
    oval(512, 430, 310, 220, 0xE8628C)
    for side: CGFloat in [-1, 1] { oval(512 + side * 62, 430, 54, 92, 0x8E2B4E) }
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
        draw()
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    }
}
