import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
for (name, pixels) in [("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32),
                        ("icon_32x32@2x", 64), ("icon_128x128", 128), ("icon_128x128@2x", 256),
                        ("icon_256x256", 256), ("icon_256x256@2x", 512),
                        ("icon_512x512", 512), ("icon_512x512@2x", 1024)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: pixels * 4, bitsPerPixel: 32)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let cg = NSGraphicsContext.current!.cgContext
    cg.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let base = NSBezierPath(roundedRect: CGRect(x: 64, y: 64, width: 896, height: 896), xRadius: 205, yRadius: 205)
    NSGradient(colors: [NSColor(srgbRed: 0.035, green: 0.13, blue: 0.20, alpha: 1),
                       NSColor(srgbRed: 0.07, green: 0.40, blue: 0.43, alpha: 1)])!
        .draw(in: base, angle: 65)
    for arm in 0..<3 {
        let path = NSBezierPath()
        for step in 0...240 {
            let t = CGFloat(step) / 240
            let angle = t * .pi * 2.2 + CGFloat(arm) * .pi * 2 / 3
            let radius = 38 + 325 * t
            let point = CGPoint(x: 512 + cos(angle) * radius, y: 512 + sin(angle) * radius)
            if step == 0 { path.move(to: point) } else { path.line(to: point) }
        }
        path.lineWidth = 35
        path.lineCapStyle = .round
        NSColor(srgbRed: 0.57, green: 0.94, blue: 0.88, alpha: 0.95).setStroke()
        path.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(name + ".png"))
}
