// Renders Dial's app icon: a black rounded square with three white bars.
// Usage: swift make-icon.swift <output-dir> [logo.svg]   (writes Dial.iconset/, then run iconutil)

import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    .appendingPathComponent("Dial.iconset")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let s = CGFloat(px) / 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // macOS icon grid: 824pt body inset 100pt, with a soft drop shadow.
    let body = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = CGPath(roundedRect: body, cornerWidth: 186 * s, cornerHeight: 186 * s, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 28 * s, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.addPath(shape)
    ctx.setFillColor(NSColor(white: 0.07, alpha: 1).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Subtle top sheen.
    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [NSColor(white: 1, alpha: 0.07).cgColor, NSColor(white: 1, alpha: 0).cgColor] as CFArray,
                          locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 924 * s), end: CGPoint(x: 0, y: 512 * s), options: [])
    ctx.restoreGState()

    // Centre mark: the logo SVG if given as 2nd argument, otherwise three bars.
    if CommandLine.arguments.count > 2, let logo = NSImage(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])) {
        let side: CGFloat = 500 * s
        logo.draw(in: NSRect(x: (CGFloat(px) - side) / 2, y: (CGFloat(px) - side) / 2, width: side, height: side))
    } else {
        let w: CGFloat = 92, gap: CGFloat = 58
        let heights: [CGFloat] = [250, 430, 320]
        let total = w * 3 + gap * 2
        let baseY: CGFloat = 512 - 430 / 2
        for (i, h) in heights.enumerated() {
            let x = 512 - total / 2 + CGFloat(i) * (w + gap)
            let r = CGRect(x: x * s, y: baseY * s, width: w * s, height: h * s)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: 10 * s, cornerHeight: 10 * s, transform: nil))
        }
        ctx.setFillColor(NSColor(white: 0.96, alpha: 1).cgColor)
        ctx.fillPath()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
print("wrote \(out.path)")
