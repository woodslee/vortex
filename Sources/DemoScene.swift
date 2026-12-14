import AppKit

enum DemoScene {
    static let size = CGSize(width: 1440, height: 900)

    static func makeImage(wallpaperOnly: Bool = false) -> CGImage {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width),
            pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: Int(size.width) * 4, bitsPerPixel: 32)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.translateBy(x: 0, y: size.height)
        context.cgContext.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)

        let background = NSGradient(colors: [color(0x102C3B), color(0x18716F), color(0xC6CFAD)])!
        background.draw(in: CGRect(origin: .zero, size: size), angle: 36)
        for i in 0..<5 {
            let path = NSBezierPath()
            let offset = CGFloat(i) * 110
            path.move(to: CGPoint(x: -160, y: 620 + offset))
            path.curve(to: CGPoint(x: 1600, y: 170 + offset),
                controlPoint1: CGPoint(x: 480, y: -320 + offset),
                controlPoint2: CGPoint(x: 940, y: 1240 + offset))
            path.lineWidth = 95
            color(i.isMultiple(of: 2) ? 0x68B9AD : 0xB4D4B7, alpha: 0.16).setStroke()
            path.stroke()
        }
        // Wallpaper contours make its own inward flow visible even without
        // a window, icon, or text passing under the vortex.
        for i in 0..<22 {
            let path = NSBezierPath()
            let offset = CGFloat(i) * 48 - 350
            path.move(to: CGPoint(x: -120, y: 420 + offset))
            path.curve(to: CGPoint(x: 1560, y: 640 + offset),
                controlPoint1: CGPoint(x: 420, y: -140 + offset),
                controlPoint2: CGPoint(x: 980, y: 1220 + offset))
            path.lineWidth = i.isMultiple(of: 4) ? 3 : 1.5
            color(0xBDE8CA, alpha: i.isMultiple(of: 4) ? 0.24 : 0.12).setStroke()
            path.stroke()
        }
        if wallpaperOnly {
            NSGraphicsContext.restoreGraphicsState()
            return bitmap.cgImage!
        }
        fill(CGRect(x: 0, y: 0, width: 1440, height: 30), color(0x0C2732, alpha: 0.46))
        text("●    Finder     文件     编辑     显示     前往     窗口     帮助", x: 22, y: 7, size: 13, color: .white, weight: .medium)
        text("◉    ◒    Wi-Fi     100%     周二  11:24", x: 1150, y: 7, size: 12, color: .white)

        // A recognisable desktop with overlapping windows gives the effect texture.
        window(CGRect(x: 108, y: 120, width: 790, height: 510), title: "工作空间", base: 0xF5F6F4)
        fill(CGRect(x: 109, y: 166, width: 170, height: 450), color(0xE5EAE7))
        text("个人收藏", x: 129, y: 186, size: 11, color: color(0x788681), weight: .semibold)
        let labels = ["◷  最近使用", "☁  iCloud 云盘", "▣  桌面", "▤  文稿", "↓  下载", "⌂  项目"]
        for (index, label) in labels.enumerated() {
            let y = 220 + CGFloat(index) * 37
            if index == 2 { rounded(CGRect(x: 120, y: y - 7, width: 148, height: 31), radius: 7, color: color(0xC9D7D0)) }
            text(label, x: 135, y: y, size: 13, color: color(0x344B42))
        }
        text("桌面", x: 308, y: 188, size: 25, color: color(0x223A32), weight: .semibold)
        text("让灵感保持流动。", x: 308, y: 224, size: 13, color: color(0x7D8E85))
        let names = ["设计素材", "Vortex", "旅行照片", "灵感记录", "实验笔记", "归档"]
        for index in 0..<6 {
            let x = 325 + CGFloat(index % 3) * 175
            let y = 285 + CGFloat(index / 3) * 160
            rounded(CGRect(x: x, y: y + 7, width: 89, height: 61), radius: 9, color: color(0x60B8CE))
            rounded(CGRect(x: x + 3, y: y, width: 37, height: 18), radius: 5, color: color(0x86D1DF))
            rounded(CGRect(x: x, y: y + 18, width: 89, height: 53), radius: 7, color: color(0x7BCADD))
            text(names[index], x: x + 10, y: y + 86, size: 13, color: color(0x3E5149))
        }

        window(CGRect(x: 780, y: 285, width: 480, height: 440), title: "备忘录", base: 0xFFFDF6)
        text("一些流动的想法", x: 816, y: 365, size: 26, color: color(0x34443B), weight: .semibold)
        text("周二 · 灵感随手记", x: 816, y: 406, size: 12, color: color(0x9D9D8F))
        let lines = ["海面上的涟漪，桌面上的旋涡。", "", "让窗口、文字和颜色", "沿着水流的轨迹旋转，", "缓缓汇入一个移动的中心。", "", "保持好奇，让画面流动起来。"]
        for (index, line) in lines.enumerated() {
            text(line, x: 816, y: 452 + CGFloat(index) * 27, size: 17, color: color(0x637167))
        }
        for (index, name) in ["项目", "灵感", "截图"].enumerated() {
            let y = 110 + CGFloat(index) * 107
            rounded(CGRect(x: 1328, y: y, width: 58, height: 46), radius: 8, color: color(0x8CCBDD))
            text(name, x: 1341, y: y + 57, size: 12, color: .white)
        }
        rounded(CGRect(x: 476, y: 805, width: 488, height: 76), radius: 23, color: color(0xDFEEE8, alpha: 0.43))
        let dockColors: [UInt32] = [0x65B5EB, 0xF2F3F0, 0xE6C86F, 0x6CB9B2, 0x758CA0, 0xD59485, 0xB4C5B4]
        for (index, value) in dockColors.enumerated() {
            let x = 493 + CGFloat(index) * 65
            rounded(CGRect(x: x, y: 818, width: 51, height: 51), radius: 12, color: color(value))
            text(["⌘", "✉", "▤", "◉", ">_", "♫", "⚙"][index], x: x + 12, y: 829, size: 25, color: .white, weight: .semibold)
        }
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.cgImage!
    }

    private static func window(_ rect: CGRect, title: String, base: UInt32) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.23)
        shadow.shadowBlurRadius = 28
        shadow.shadowOffset = CGSize(width: 0, height: 10)
        shadow.set()
        rounded(rect, radius: 13, color: color(base))
        NSGraphicsContext.restoreGraphicsState()
        for (index, value) in [UInt32(0xED7065), 0xEDC353, 0x65C176].enumerated() {
            color(value).setFill()
            NSBezierPath(ovalIn: CGRect(x: rect.minX + 17 + CGFloat(index) * 21,
                y: rect.minY + 18, width: 12, height: 12)).fill()
        }
        text(title, x: rect.midX - 35, y: rect.minY + 15, size: 13, color: color(0x66726B), weight: .medium)
        fill(CGRect(x: rect.minX + 1, y: rect.minY + 45, width: rect.width - 2, height: 1), color(0xD8DFD9))
    }

    private static func text(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat,
                             color: NSColor, weight: NSFont.Weight = .regular) {
        (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color
        ])
    }
    private static func color(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
            green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: alpha)
    }
    private static func fill(_ rect: CGRect, _ color: NSColor) {
        color.setFill()
        NSBezierPath(rect: rect).fill()
    }
    private static func rounded(_ rect: CGRect, radius: CGFloat, color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }
}
