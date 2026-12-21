// DMG window background: charcoal with the icon's green rising from the bottom, and a white curved arrow from the app
// (left) to the Applications link (right).
// Positions must match dmg/layout.sh. build.sh runs this: swift Icon/make-dmg-background.swift <output folder>
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let width: CGFloat = 640, height: CGFloat = 400
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: srgb, components: [r / 255, g / 255, b / 255, a])!
}

func gradient(_ stops: [(CGColor, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: srgb, colors: stops.map(\.0) as CFArray, locations: stops.map(\.1))!
}

func draw(scale: CGFloat) -> CGImage {
    let ctx = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8,
                        bytesPerRow: 0, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Flip to y-down, like Finder's icon positions.
    ctx.translateBy(x: 0, y: height * scale)
    ctx.scaleBy(x: scale, y: -scale)

    // Charcoal, so the green icon stands out, with green light rising from the bottom edge. Finder's window shows
    // only the top 372 pt (its title bar takes the rest), so the green is full there.
    let top = CGPoint(x: 0, y: 0), bottom = CGPoint(x: 0, y: 372)
    ctx.drawLinearGradient(gradient([(rgb(28, 31, 30), 0), (rgb(14, 16, 15), 1)]), start: top, end: bottom, options: [.drawsAfterEndLocation])
    ctx.drawLinearGradient(gradient([(rgb(22, 163, 74, 0), 0), (rgb(22, 163, 74, 0.18), 0.6), (rgb(34, 197, 94, 0.55), 1)]),
                           start: top, end: bottom, options: [.drawsAfterEndLocation])

    // Finder draws the icons' names in black even in Dark Mode, so each sits on a light box, as in Firefox's DMG.
    // Finder puts a 13 pt name from 268 to 280 pt, centred under its icon. Both boxes take the longer name's width.
    let font = CTFontCreateUIFontForLanguage(.system, 13, nil)!
    let widest = ["Moniturn.app", "Applications"].map { name in
        CTLineGetTypographicBounds(CTLineCreateWithAttributedString(
            NSAttributedString(string: name, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])), nil, nil, nil)
    }.max()!
    let boxWidth = max(120, widest + 28)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 4, color: rgb(2, 30, 14, 0.35))
    ctx.setFillColor(rgb(220, 252, 231, 0.92))
    for x: CGFloat in [160, 480] {
        ctx.addPath(CGPath(roundedRect: CGRect(x: x - boxWidth / 2, y: 262, width: boxWidth, height: 24),
                           cornerWidth: 7, cornerHeight: 7, transform: nil))
    }
    ctx.fillPath()
    ctx.restoreGState()

    // Curved arrow over the gap between the two 128 pt icons centred at (160, 190) and (480, 190).
    let from = CGPoint(x: 236, y: 176), control = CGPoint(x: 320, y: 92), to = CGPoint(x: 402, y: 172)
    let angle = atan2(to.y - control.y, to.x - control.x), head: CGFloat = 20, spread: CGFloat = 0.5
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 8, color: rgb(0, 0, 0, 0.45))
    ctx.setStrokeColor(rgb(255, 255, 255, 0.95))
    ctx.setLineWidth(6)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: from)
    ctx.addQuadCurve(to: to, control: control)
    ctx.move(to: CGPoint(x: to.x - head * cos(angle - spread), y: to.y - head * sin(angle - spread)))
    ctx.addLine(to: to)
    ctx.addLine(to: CGPoint(x: to.x - head * cos(angle + spread), y: to.y - head * sin(angle + spread)))
    ctx.strokePath()
    ctx.restoreGState()

    return ctx.makeImage()!
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for (scale, name) in [(1, "background.png"), (2, "background@2x.png")] as [(CGFloat, String)] {
    let dest = CGImageDestinationCreateWithURL(folder.appendingPathComponent(name) as CFURL,
                                               UTType.png.identifier as CFString, 1, nil)!
    let dpi = 72 * scale
    CGImageDestinationAddImage(dest, draw(scale: scale),
                               [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { fatalError("could not write \(name)") }
}
