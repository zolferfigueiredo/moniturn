// App icon: a dark screen behind a lit green one, and a curved arrow turning from the dark one to the lit one, on a
// deep green plate. build.sh runs this: swift Icon/make-icon.swift <output.iconset>
import AppKit

// Soft bevel: light glows in from the top edges and shade from the bottom ones, so the shape looks rounded.
// Each glow is the blurred shadow of everything outside the shape, clipped to the shape. The caster is drawn
// far off-canvas and only its shadow is shifted back, so no hard fill lands on the anti-aliased edge.
func bevel(_ path: NSBezierPath, light: NSColor, dark: NSColor, blur: CGFloat, offset: CGFloat) {
    let away: CGFloat = 100_000
    for (color, dy) in [(dark, offset), (light, -offset)] {
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let outside = NSBezierPath(rect: path.bounds.insetBy(dx: -4 * (blur + offset), dy: -4 * (blur + offset)))
        outside.append(path)
        outside.windingRule = .evenOdd
        outside.transform(using: AffineTransform(translationByX: away, byY: 0))
        let glow = NSShadow()
        glow.shadowColor = color
        glow.shadowOffset = NSSize(width: -away, height: dy)
        glow.shadowBlurRadius = blur
        glow.set()
        outside.fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func draw(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels) / 1024
    // The sketch the logo was picked from is drawn on a 100 unit grid, y down, with the plate from 4 to 96.
    let unit = 824 / 92 * s
    func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: 100 * s + (x - 4) * unit, y: 924 * s - (y - 4) * unit) }
    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
        NSRect(origin: point(x, y + h), size: NSSize(width: w * unit, height: h * unit))
    }
    func rounded(_ r: NSRect, _ radius: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: radius * unit, yRadius: radius * unit) }

    // macOS icon grid: an 824-unit rounded square centred in 1024.
    let plate = NSBezierPath(roundedRect: NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s), xRadius: 185 * s, yRadius: 185 * s)
    NSGradient(colors: [rgb(0x166534), rgb(0x14532D), rgb(0x052E16)])!.draw(in: plate, angle: -90)
    // The lit screen's glow on the plate.
    NSGradient(starting: rgb(0x4ADE80, 0.35), ending: rgb(0x4ADE80, 0))!
        .draw(in: plate, relativeCenterPosition: NSPoint(x: 0.25, y: -0.15))
    bevel(plate, light: NSColor(white: 1, alpha: 0.3), dark: rgb(0x022C16, 0.5), blur: 40 * s, offset: 14 * s)

    // The screen that is off, behind.
    let back = rounded(rect(14, 22, 46, 30), 4)
    rgb(0x1F2937).setFill()
    back.fill()
    rgb(0x374151).setStroke()
    back.lineWidth = 1.2 * unit
    back.stroke()
    rgb(0x0B0F14).setFill()
    rounded(rect(17, 25, 40, 24), 2).fill()

    // The lit screen, in front, with a soft shadow on the one behind.
    let front = rounded(rect(38, 40, 48, 32), 4)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -6 * s)
    shadow.shadowBlurRadius = 28 * s
    shadow.shadowColor = rgb(0x011208, 0.5)
    shadow.set()
    rgb(0x0B1F17).setFill()
    front.fill()
    NSGraphicsContext.restoreGraphicsState()
    rgb(0xBBF7D0).setStroke()
    front.lineWidth = 1.2 * unit
    front.stroke()
    let glass = rounded(rect(41, 43, 42, 26), 2)
    NSGradient(starting: rgb(0x86EFAC), ending: rgb(0x22C55E))!.draw(in: glass, angle: -35)
    bevel(glass, light: NSColor(white: 1, alpha: 0.6), dark: rgb(0x15803D, 0.5), blur: 10 * s, offset: 4 * s)
    rgb(0xBBF7D0).setFill()
    NSBezierPath(rect: rect(58, 72, 8, 6)).fill()
    rounded(rect(50, 78, 24, 3), 1.5).fill()

    // The turn, from the dark screen over to the lit one.
    let arrow = NSBezierPath()
    arrow.move(to: point(52, 18))
    arrow.curve(to: point(82, 34), controlPoint: point(80, 12))
    arrow.lineWidth = 3 * unit
    arrow.lineCapStyle = .round
    NSColor.white.setStroke()
    arrow.stroke()
    let head = NSBezierPath()
    head.move(to: point(82.5, 39))
    head.line(to: point(85.5, 33.7))
    head.line(to: point(78.5, 34.3))
    head.close()
    head.lineJoinStyle = .round
    head.lineWidth = 0.8 * unit
    NSColor.white.setFill()
    head.fill()
    head.stroke()

    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
// Nothing under 64 px: macOS 26 puts small drawn sizes on a grey plate, and scales the 64 px one down cleanly.
for points in [32, 128, 256, 512] {
    for scale in [1, 2] where points * scale >= 64 {
        try draw(pixels: points * scale).write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
