import AppKit
import Foundation

// Renders a crisp Braun / Swiss precision instrument macOS app icon (1024x1024)
let size = NSSize(width: 1024, height: 1024)
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(size.width),
    pixelsHigh: Int(size.height),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
let cg = ctx.cgContext

// Outer warm graphite hardware chassis (macOS squircle proportion)
let inset: CGFloat = 92
let cardRect = CGRect(x: inset, y: inset, width: 1024 - inset * 2, height: 1024 - inset * 2)
let outerPath = NSBezierPath(roundedRect: cardRect, xRadius: 196, yRadius: 196)
NSColor(calibratedRed: 0.086, green: 0.084, blue: 0.080, alpha: 1.0).setFill() // matte graphite #161514
outerPath.fill()

// Subtle machined anodized inner bezel hairline
let bezelRect = cardRect.insetBy(dx: 22, dy: 22)
let bezelPath = NSBezierPath(roundedRect: bezelRect, xRadius: 176, yRadius: 176)
NSColor(calibratedRed: 0.24, green: 0.23, blue: 0.21, alpha: 1.0).setStroke()
bezelPath.lineWidth = 4
bezelPath.stroke()

// Recessed warm mineral paper gauge window inside
let dialRect = CGRect(x: 204, y: 268, width: 616, height: 488)
let dialPath = NSBezierPath(roundedRect: dialRect, xRadius: 34, yRadius: 34)
NSColor(calibratedRed: 0.949, green: 0.941, blue: 0.922, alpha: 1.0).setFill() // #F2F0EB
dialPath.fill()

// Precision segmented hardware ticks (12 vertical bars across dial)
let totalTicks = 12
let filledTicks = 9
let marginX: CGFloat = 256
let totalW: CGFloat = 512
let gap: CGFloat = 14
let tickW = (totalW - gap * CGFloat(totalTicks - 1)) / CGFloat(totalTicks)
let tickH: CGFloat = 180
let tickY: CGFloat = 456

for i in 0..<totalTicks {
    let x = marginX + CGFloat(i) * (tickW + gap)
    let r = CGRect(x: x, y: tickY, width: tickW, height: tickH)
    if i < filledTicks - 1 {
        NSColor(calibratedRed: 0.086, green: 0.084, blue: 0.080, alpha: 1.0).setFill()
    } else if i == filledTicks - 1 {
        // Single Rams Signal Vermilion active head tick
        NSColor(calibratedRed: 0.851, green: 0.263, blue: 0.094, alpha: 1.0).setFill() // #D94318
    } else {
        NSColor(calibratedRed: 0.84, green: 0.82, blue: 0.78, alpha: 1.0).setFill()
    }
    NSBezierPath(rect: r).fill()
}

// Calibration rule & micro ticks under gauge
let ruleY: CGFloat = 398
cg.setStrokeColor(NSColor(calibratedRed: 0.55, green: 0.52, blue: 0.48, alpha: 1.0).cgColor)
cg.setLineWidth(3)
cg.move(to: CGPoint(x: marginX, y: ruleY))
cg.addLine(to: CGPoint(x: marginX + totalW, y: ruleY))
cg.strokePath()

for step in 0...4 {
    let sx = marginX + (totalW / 4.0) * CGFloat(step)
    cg.move(to: CGPoint(x: sx, y: ruleY))
    cg.addLine(to: CGPoint(x: sx, y: ruleY - 18))
    cg.strokePath()
}

// Subtle red LED indicator on top right of dial
let ledRect = CGRect(x: 742, y: 690, width: 24, height: 24)
NSColor(calibratedRed: 0.851, green: 0.263, blue: 0.094, alpha: 1.0).setFill()
NSBezierPath(ovalIn: ledRect).fill()

// Bottom engraved mono label
let attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.monospacedSystemFont(ofSize: 42, weight: .medium),
    .foregroundColor: NSColor(calibratedRed: 0.086, green: 0.084, blue: 0.080, alpha: 1.0),
    .kern: 6.0
]
let title = NSAttributedString(string: "QUOTA", attributes: attrs)
title.draw(at: NSPoint(x: 256, y: 306))

NSGraphicsContext.restoreGraphicsState()

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
if let png = rep.representation(using: .png, properties: [:]) {
    try png.write(to: URL(fileURLWithPath: outPath))
}
