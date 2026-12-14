import AppKit
import ImageIO
import UniformTypeIdentifiers
import simd

enum SelfCheck {
    static func run() throws {
        let arguments = CommandLine.arguments
        let output: URL
        if let index = arguments.firstIndex(of: "--output-dir"), arguments.count > index + 1 {
            output = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
        } else {
            output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("build/preview", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let renderer = try VortexRenderer(size: DemoScene.size, demoImage: DemoScene.makeImage())
        let baseline = try renderer.renderOffscreen(time: 0, strength: 0)
        try renderer.advanceOffscreen(time: 0, duration: 2.8, resetHistory: true)
        let first = try renderer.renderOffscreen(time: 2.8)
        let overlay = try renderer.renderOffscreen(time: 2.8, overlay: true)
        try renderer.advanceOffscreen(time: 2.8, duration: 4.4)
        let later = try renderer.renderOffscreen(time: 7.2)
        try save(baseline, to: output.appendingPathComponent("desktop.png"))
        try save(first, to: output.appendingPathComponent("vortex.png"))
        try save(later, to: output.appendingPathComponent("vortex-later.png"))
        try save(overlay, to: output.appendingPathComponent("overlay.png"))

        let a = bytes(baseline), b = bytes(first), c = bytes(later), d = bytes(overlay)
        var insideChanges = 0
        var animatedChanges = 0
        var outsideSamples = 0
        let width = baseline.width, height = baseline.height
        let cx = Float(width) * 0.56, cy = Float(height) * 0.48
        let radius = min(320, Float(height) * 0.34)
        for y in stride(from: 0, to: height, by: 3) {
            for x in stride(from: 0, to: width, by: 3) {
                let offset = (y * width + x) * 4
                let distance = hypot(Float(x) - cx, Float(y) - cy)
                if distance > radius * 1.65 + 2 {
                    try require(a[offset..<offset + 4] == b[offset..<offset + 4], "旋涡范围外的桌面发生了变化")
                    try require(d[offset + 3] == 0, "覆盖层范围外必须完全透明")
                    outsideSamples += 1
                } else if distance < radius * 0.72 {
                    if a[offset..<offset + 3] != b[offset..<offset + 3] { insideChanges += 1 }
                    if b[offset..<offset + 3] != c[offset..<offset + 3] { animatedChanges += 1 }
                    try require(d[offset + 3] == 255, "旋涡内部覆盖层应有完整画面")
                }
                try require(d[offset] <= d[offset + 3] && d[offset + 1] <= d[offset + 3]
                    && d[offset + 2] <= d[offset + 3], "覆盖层颜色必须使用预乘 Alpha")
            }
        }
        try require(outsideSamples > 1000 && insideChanges > 1000 && animatedChanges > 1000,
                    "旋涡需要产生足够的图像变形和持续动画")

        try checkClockwiseRotation()
        try checkSmoothMotion()
        try checkWallpaperAndWake(output: output)
        try checkSurfaceContinuity()
        try checkBallEffect(output: output)
        try checkAdaptiveRelief(output: output)
        try checkSettings()
        try checkConfiguredRendering()
        print("PASS: Metal shader compiled and rendered on \(renderer.device.name)")
        print("PASS: transparent exterior, unchanged desktop, premultiplied alpha, animated distortion")
        print("Preview images: \(output.path)")
    }

    private static func checkWallpaperAndWake(output: URL) throws {
        let renderer = try VortexRenderer(size: DemoScene.size, demoImage: DemoScene.makeImage(wallpaperOnly: true))
        let baseline = try renderer.renderOffscreen(time: 0, strength: 0)
        try renderer.advanceOffscreen(time: 0, duration: 2.8, resetHistory: true)
        let deformed = try renderer.renderOffscreen(time: 2.8)
        try save(baseline, to: output.appendingPathComponent("wallpaper.png"))
        try save(deformed, to: output.appendingPathComponent("wallpaper-vortex.png"))
        let originalPixels = bytes(baseline), deformedPixels = bytes(deformed)
        var changed = 0
        for y in 220..<650 {
            for x in 600..<1000 {
                let offset = (y * baseline.width + x) * 4
                if originalPixels[offset..<offset + 3] != deformedPixels[offset..<offset + 3] { changed += 1 }
            }
        }
        try require(changed > 100_000, "没有窗口时，背景壁纸本身也必须参与吸入变形")

        let size = CGSize(width: 720, height: 450)
        let ringRenderer = try VortexRenderer(size: size, demoImage: makeRadialMarker(size: size))
        try ringRenderer.advanceOffscreen(time: 0, duration: 0.45)
        let ring = try ringRenderer.renderOffscreen(time: 0.45)
        let ringPixels = bytes(ring)
        let radius: Float = 450 * 0.34
        var peak = 0
        var peakValue: Float = 0
        for distance in 15..<Int(radius * 0.8) {
            var brightness: Float = 0
            for i in 0..<72 {
                let angle = Float(i) * 2 * .pi / 72
                let x = Int((720 * 0.56 + cos(angle) * Float(distance)).rounded())
                let y = Int((450 * 0.48 + sin(angle) * Float(distance)).rounded())
                brightness += Float(ringPixels[(y * 720 + x) * 4 + 2])
            }
            if brightness > peakValue { peakValue = brightness; peak = distance }
        }
        try require(Float(peak) < radius * 0.55 && Float(peak) > radius * 0.15,
                    "背景标记需要明显向中心收拢，而不只是绕中心旋转")

        let wakeRenderer = try VortexRenderer(size: DemoScene.size, demoImage: DemoScene.makeImage(wallpaperOnly: true))
        let start = SIMD2<Float>(420, 450), end = SIMD2<Float>(820, 450)
        let probeX = 200, probeY = 450
        let offset = (probeY * baseline.width + probeX) * 4
        try wakeRenderer.advanceOffscreen(time: 0, duration: 2.8, center: start)
        let wake = try wakeRenderer.renderOffscreen(time: 2.8 + 1.0 / 60.0, overlay: true,
            center: end, deltaTime: 1.0 / 60.0)
        let wakePixels = bytes(wake)
        try require(wakePixels[offset + 3] > 180, "旋涡离开后应保留短暂的背景拖尾")
        let wakeScene = try wakeRenderer.renderOffscreen(time: 2.85, center: end,
            deltaTime: 0, resetHistory: false)
        try save(wakeScene, to: output.appendingPathComponent("wallpaper-wake.png"))
        var recovered: CGImage = wake
        for frame in 1...30 {
            recovered = try wakeRenderer.renderOffscreen(time: 2.85 + Float(frame) * 0.05,
                center: end, deltaTime: 0.05, resetHistory: false)
        }
        let recoveredPixels = bytes(recovered)
        try require(recoveredPixels[offset..<offset + 4] == originalPixels[offset..<offset + 4],
                    "拖尾消失后，背景必须准确恢复原状")
        print("PASS: wallpaper-only suction (\(changed) changed pixels), radial ring pulled from 0.68R to \(Float(peak) / radius)R, wake retained and restored")
    }

    private static func makeRadialMarker(size: CGSize, ringRadius: Float = 0.68) -> CGImage {
        let width = Int(size.width), height = Int(size.height)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let radius = Float(height) * 0.34
        for y in 0..<height {
            for x in 0..<width {
                let r = hypot(Float(x) - Float(width) * 0.56, Float(y) - Float(height) * 0.48) / radius
                let value = UInt8(12 + 220 * exp(-pow((r - ringRadius) / 0.025, 2)))
                let offset = (y * width + x) * 4
                pixels[offset] = value
                pixels[offset + 1] = value
                pixels[offset + 2] = value
            }
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
                .union(.byteOrder32Little), provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)!
    }

    private static func checkSmoothMotion() throws {
        let sizes: [SIMD2<Float>] = [SIMD2(1440, 900), SIMD2(900, 1440), SIMD2(640, 480)]
        var maxVelocityError: Float = 0
        var maxAccelerationError: Float = 0
        var edgeReturns = 0
        let dt: Float = 1.0 / 60.0
        for size in sizes {
            for seed: UInt64 in [1, 42, 999] {
                var motion = VortexMotion(size: size, seed: seed)
                for _ in 0..<36_000 {
                    let oldPosition = motion.center
                    let oldVelocity = motion.velocity
                    let oldAcceleration = motion.acceleration
                    let oldAge = motion.age
                    motion.step(dt)
                    let margin = motion.radius * 0.58
                    try require(motion.center.x >= margin && motion.center.x <= size.x - margin
                        && motion.center.y >= margin && motion.center.y <= size.y - margin, "旋涡移出了屏幕边界")
                    try require(motion.age > oldAge, "边缘折返不得重置旋转时间")
                    // Finite differences catch sharp corners/jumps, especially at
                    // spline knots and reflected control points near the edges.
                    let positionDerivative = (motion.center - oldPosition) / dt
                    let velocityDerivative = (motion.velocity - oldVelocity) / dt
                    let velocityError = simd_length(positionDerivative - (oldVelocity + motion.velocity) / 2)
                    let accelerationError = simd_length(velocityDerivative - (oldAcceleration + motion.acceleration) / 2)
                    maxVelocityError = max(maxVelocityError, velocityError)
                    maxAccelerationError = max(maxAccelerationError, accelerationError)
                    try require(velocityError < 0.10, "轨迹出现了位置跳变或突然改变速度")
                    try require(accelerationError < 0.10, "曲线连接或边缘折返处的加速度不连续")
                }
                try require(motion.edgeTurns > 10, "移动测试需要覆盖足够多次边缘折返")
                edgeReturns += motion.edgeTurns
            }
        }
        print("PASS: 9 × 10 minutes of smooth motion, \(edgeReturns) edge returns; derivative errors \(maxVelocityError), \(maxAccelerationError)")
    }

    private static func checkClockwiseRotation() throws {
        let size = CGSize(width: 720, height: 450)
        let marker = makeRotationMarker(size: size)
        let renderer = try VortexRenderer(size: size, demoImage: marker)
        // Physical flow has no angular reset. Exercise the same moving markers
        // at different absolute clock times, including the old reset boundaries.
        let times: [Float] = [0.9, 3.075, 6.20, 12.45, 19.1, 59.95, 599.95]
        for time in times {
            try renderer.advanceOffscreen(time: time, duration: 0.10, resetHistory: true)
            let before = try renderer.renderOffscreen(time: time + 0.10)
            try renderer.advanceOffscreen(time: time + 0.10, duration: 0.10)
            let after = try renderer.renderOffscreen(time: time + 0.20)
            for radius: Float in [0.30, 0.50, 0.70, 1.0, 1.3] {
                let a = try markerAngle(before, radius: radius)
                let b = try markerAngle(after, radius: radius)
                let change = atan2(sin(b - a), cos(b - a))
                try require(change > 0.003 && change < 0.70,
                            "旋涡必须持续顺时针旋转：t=\(time)，r=\(radius)，角度变化=\(change)")
            }
        }
        print("PASS: clockwise GPU marker transport at 5 radii across 7 clock times")
    }

    private static func checkSurfaceContinuity() throws {
        let width = 720, height = 450
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                pixels[i] = 120
                pixels[i + 1] = UInt8(32 + y * 180 / height)
                pixels[i + 2] = UInt8(32 + x * 180 / width)
            }
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
                .union(.byteOrder32Little), provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)!
        let renderer = try VortexRenderer(size: CGSize(width: width, height: height), demoImage: image)
        let center = SIMD2<Float>(360, 225)
        let baseline = bytes(try renderer.renderOffscreen(time: 0, strength: 0, center: center))
        try renderer.advanceOffscreen(time: 0, duration: 3, center: center, resetHistory: true)
        let deformed = bytes(try renderer.renderOffscreen(time: 3, center: center))
        let radius: Float = 450 * 0.34
        var maxEdgeChange = 0
        var maxNeighborStep = 0
        for sign in [-1, 1] {
            for distance in Int(radius * 0.80)...Int(radius * 1.78) {
                let x = 360 + sign * distance
                let i = (225 * width + x) * 4
                let next = (225 * width + x + sign) * 4
                for c in 0..<3 {
                    maxNeighborStep = max(maxNeighborStep, abs(Int(deformed[i + c]) - Int(deformed[next + c])))
                    if Float(distance) >= radius * 1.60 {
                        maxEdgeChange = max(maxEdgeChange, abs(Int(deformed[i + c]) - Int(baseline[i + c])))
                    }
                }
            }
        }
        try require(maxNeighborStep <= 4, "背景到旋涡的过渡出现了图像接缝或明显折线")
        try require(maxEdgeChange <= 1, "外围流场必须连续衔接原背景")
        print("PASS: continuous surface boundary; maximum gradient step \(maxNeighborStep)/255, outer change \(maxEdgeChange)/255")
    }

    private static func checkBallEffect(output: URL) throws {
        let scene = try VortexRenderer(size: DemoScene.size, demoImage: DemoScene.makeImage(), effect: .ball)
        let baseline = bytes(try scene.renderOffscreen(time: 0, strength: 0))
        try scene.advanceOffscreen(time: 0, duration: 0.45)
        let ball = try scene.renderOffscreen(time: 0.45)
        let overlay = bytes(try scene.renderOffscreen(time: 0.45, overlay: true))
        try save(ball, to: output.appendingPathComponent("ball.png"))
        let rendered = bytes(ball)
        let radius = min(320, Float(DemoScene.size.height) * 0.34) * 0.425
        let center = SIMD2(Float(ball.width) * 0.56, Float(ball.height) * 0.48)
        var changed = 0
        for y in stride(from: 0, to: ball.height, by: 3) {
            for x in stride(from: 0, to: ball.width, by: 3) {
                let i = (y * ball.width + x) * 4
                if hypot(Float(x) - center.x, Float(y) - center.y) > radius * 1.45 + 3 {
                    try require(rendered[i..<i + 4] == baseline[i..<i + 4], "圆球和褶皱范围外的桌面应保持原样")
                    try require(overlay[i + 3] == 0, "褶皱范围外应完全透明")
                } else if rendered[i..<i + 3] != baseline[i..<i + 3] { changed += 1 }
                try require(overlay[i] <= overlay[i + 3] && overlay[i + 1] <= overlay[i + 3]
                    && overlay[i + 2] <= overlay[i + 3], "圆球覆盖层必须使用预乘 Alpha")
            }
        }
        try require(changed > 2_500, "缩小后的圆球需要产生可见的布面隆起")

        let wallpaper = try VortexRenderer(size: DemoScene.size,
            demoImage: DemoScene.makeImage(wallpaperOnly: true), effect: .ball)
        try wallpaper.advanceOffscreen(time: 0, duration: 0.45)
        try save(try wallpaper.renderOffscreen(time: 0.45), to: output.appendingPathComponent("wallpaper-ball.png"))

        let width = 720, height = 450
        var pixels = [UInt8](repeating: 154, count: width * height * 4)
        for alpha in stride(from: 3, to: pixels.count, by: 4) { pixels[alpha] = 255 }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
                .union(.byteOrder32Little), provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)!
        let size = CGSize(width: width, height: height)
        let cloth = try VortexRenderer(size: size, demoImage: image, effect: .ball, reliefStrength: 0)
        let c = SIMD2<Float>(360, 225)
        try cloth.advanceOffscreen(time: 0, duration: 0.45, center: c)
        let lit = bytes(try cloth.renderOffscreen(time: 0.45, center: c))
        let ballRadius: Float = 450 * 0.34 * 0.425
        var colorError = 0
        for i in stride(from: 0, to: lit.count, by: 4) {
            for channel in 0..<3 {
                colorError = max(colorError, abs(Int(lit[i + channel]) - 154))
            }
        }
        try require(colorError <= 1, "立体感强度为 0 时必须保留原图颜色")

        let fitCenter = SIMD2<Float>(360.5, 225.5)
        try cloth.advanceOffscreen(time: 0, duration: 0.8, center: fitCenter, resetHistory: true)
        let peakField = try cloth.sampleField(at: fitCenter)
        let sideField = try cloth.sampleField(at: fitCenter + SIMD2(32, 0))
        let peakHeight = peakField.w + peakField.x
        let sideHeight = sideField.w + sideField.x
        let fittedRadius = 32 / sqrt(1 - pow(sideHeight / peakHeight, 1.0 / 3.0))
        let previousRadius: Float = 450 * 0.34 * 0.85
        let previousHeight = previousRadius * 0.58
        try require(abs(fittedRadius / previousRadius - 0.50) < 0.002,
                    "GPU 几何中的圆球直径必须减小 50%")
        try require(abs(peakHeight / previousHeight - 1.50) < 0.002,
                    "凸起的绝对高度必须按原版增加 50%，独立于直径缩小")

        var foldHeights: [Float] = []
        for sample in 0..<88 {
            let angle = Float(sample) * 2 * .pi / 88
            let point = fitCenter + SIMD2<Float>(cos(angle), sin(angle)) * ballRadius * 1.10
            let field = try cloth.sampleField(at: point)
            foldHeights.append(field.x + field.w)
        }
        let tallestFold = foldHeights.max()!
        let lowestFold = foldHeights.min()!
        var crests = 0
        for i in foldHeights.indices {
            if foldHeights[i] > peakHeight * 0.012,
               foldHeights[i] > foldHeights[(i + 87) % 88],
               foldHeights[i] >= foldHeights[(i + 1) % 88] { crests += 1 }
        }
        try require(tallestFold > peakHeight * 0.025 && lowestFold < tallestFold * 0.4 && crests >= 6,
                    "球脚外围需要有多条真实高度起伏的布褶，不能只是平滑圆边")

        var finePixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let value: UInt8 = (x / 2 + y / 2).isMultiple(of: 2) ? 40 : 220
                let i = (y * width + x) * 4
                finePixels[i] = value; finePixels[i + 1] = value; finePixels[i + 2] = value
            }
        }
        let fineProvider = CGDataProvider(data: Data(finePixels) as CFData)!
        let fineImage = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
                .union(.byteOrder32Little), provider: fineProvider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)!
        let defocus = try VortexRenderer(size: size, demoImage: fineImage, effect: .ball)
        try defocus.advanceOffscreen(time: 0, duration: 0.8, center: fitCenter)
        let blurred = bytes(try defocus.renderOffscreen(time: 0.8, center: fitCenter))
        var sum: Float = 0, squared: Float = 0, count: Float = 0
        for y in 222...228 {
            for x in 357...363 {
                let value = Float(blurred[(y * width + x) * 4 + 2])
                sum += value; squared += value * value; count += 1
            }
        }
        let deviation = sqrt(max(0, squared / count - pow(sum / count, 2)))
        try require(deviation < 30, "凸起中心应明显柔化背景细节")

        let ring = try VortexRenderer(size: size,
            demoImage: makeRadialMarker(size: size, ringRadius: 0.16), effect: .ball)
        try ring.advanceOffscreen(time: 0, duration: 0.45)
        let magnified = bytes(try ring.renderOffscreen(time: 0.45))
        var peak = 0, peakValue: Float = 0
        let baseRadius: Float = 450 * 0.34
        for distance in 10..<Int(baseRadius * 0.40) {
            var brightness: Float = 0
            for i in 0..<72 {
                let angle = Float(i) * 2 * .pi / 72
                let x = Int((720 * 0.56 + cos(angle) * Float(distance)).rounded())
                let y = Int((450 * 0.48 + sin(angle) * Float(distance)).rounded())
                brightness += Float(magnified[(y * width + x) * 4 + 2])
            }
            if brightness > peakValue { peak = distance; peakValue = brightness }
        }
        try require(Float(peak) > baseRadius * 0.19 && Float(peak) < baseRadius * 0.35,
                    "圆球应加强向外撑开的纹理扭曲，形成明显凸起")

        let start = SIMD2<Float>(210, 225), end = SIMD2<Float>(510, 225)
        try cloth.advanceOffscreen(time: 0, duration: 0.45, center: start, resetHistory: true)
        let i = (250 * width + 250) * 4 + 2
        _ = try cloth.renderOffscreen(time: 0.47, center: end, deltaTime: 1.0 / 60.0)
        let wakeField = try cloth.sampleField(at: SIMD2(250, 250))
        let wakeHeight = wakeField.x + wakeField.w
        try require(wakeHeight > 1, "圆球离开后，布面应保留短暂隆起和布褶")
        try cloth.advanceOffscreen(time: 0.47, duration: 0.3, center: end)
        let settlingField = try cloth.sampleField(at: SIMD2(250, 250))
        let settlingHeight = settlingField.x + settlingField.w
        try require(settlingHeight > 0 && settlingHeight < wakeHeight,
                    "经过后的布面和褶皱应逐渐回落，而不是立刻消失或永久变形")
        try cloth.advanceOffscreen(time: 0.77, duration: 3, center: end)
        let restored = bytes(try cloth.renderOffscreen(time: 3.77, center: end))
        try require(restored[i] == 154, "布面回落后应恢复原始画面")

        cloth.effect = .vortex
        let clearedVortex = bytes(try cloth.renderOffscreen(time: 4, strength: 0))
        try require(clearedVortex == pixels, "切换至涡流时应清除圆球高度场")
        cloth.effect = .ball
        let clearedBall = bytes(try cloth.renderOffscreen(time: 4))
        try require(clearedBall == pixels, "切换至圆球时应清除旧的涡流场")
        print("PASS: ball diameter ×\(fittedRadius / previousRadius), height ×\(peakHeight / previousHeight), \(crests) cloth folds, color error \(colorError)/255, blur σ=\(deviation), settling and switch reset")
    }

    private static func checkAdaptiveRelief(output: URL) throws {
        let size = CGSize(width: 720, height: 450)
        let center = SIMD2<Float>(360.5, 225.5)
        let radius: Float = 450 * 0.34 * 0.425
        var flatEnergy: Float = 0
        var peakChange = 0
        for value: UInt8 in [0, 24, 128, 232, 255] {
            let image = makeGraySurface(size: size, value: value)
            let renderer = try VortexRenderer(size: size, demoImage: image, effect: .ball, reliefStrength: 0)
            try renderer.advanceOffscreen(time: 0, duration: 0.8, center: center)
            let off = bytes(try renderer.renderOffscreen(time: 0.8, center: center))
            renderer.reliefStrength = 0.60
            let defaultImage = try renderer.renderOffscreen(time: 0.8, center: center)
            let medium = bytes(defaultImage)
            renderer.reliefStrength = 1
            let high = bytes(try renderer.renderOffscreen(time: 0.8, center: center))
            var mediumEnergy: Float = 0, highEnergy: Float = 0
            var maxMedium = 0, maxHigh = 0
            for y in 0..<450 {
                for x in 0..<720 {
                    let i = (y * 720 + x) * 4 + 2
                    let a = abs(Int(medium[i]) - Int(off[i]))
                    let b = abs(Int(high[i]) - Int(off[i]))
                    mediumEnergy += Float(a); highEnergy += Float(b)
                    maxMedium = max(maxMedium, a); maxHigh = max(maxHigh, b)
                    if hypot(Float(x) - center.x, Float(y) - center.y) > radius * 1.45 + 3 {
                        try require(a == 0 && b == 0, "立体明暗不得影响球面和褶皱范围外的背景")
                    }
                    try require(off[i] == value, "关闭立体明暗后，单色画面必须保持原色")
                }
            }
            try require(maxMedium >= 4 && mediumEnergy > 500, "单色背景下需要出现可见的轻微立体层次")
            try require(maxMedium <= 13 && maxHigh <= 21, "立体明暗不得超过默认 4.8%、最大 8% 的亮度界限")
            try require(highEnergy > mediumEnergy * 1.3, "调高立体感强度应连续增强效果")
            if value == 128 { flatEnergy = mediumEnergy }
            if value == 0 { try save(defaultImage, to: output.appendingPathComponent("ball-solid-black.png")) }
            if value == 255 { try save(defaultImage, to: output.appendingPathComponent("ball-solid-white.png")) }
            peakChange = max(peakChange, maxMedium)
        }
        let checker = try VortexRenderer(size: size,
            demoImage: makeGraySurface(size: size, value: 128, checker: true), effect: .ball, reliefStrength: 0)
        try checker.advanceOffscreen(time: 0, duration: 0.8, center: center)
        let without = bytes(try checker.renderOffscreen(time: 0.8, center: center))
        checker.reliefStrength = 0.60
        let with = bytes(try checker.renderOffscreen(time: 0.8, center: center))
        var detailEnergy: Float = 0
        for i in stride(from: 2, to: without.count, by: 4) {
            detailEnergy += Float(abs(Int(with[i]) - Int(without[i])))
        }
        try require(detailEnergy < flatEnergy * 0.55, "纹理丰富的背景应自动减弱附加明暗")
        print("PASS: adaptive relief on 5 solid tones (default max \(peakChange)/255), 0/60/100% response, textured gain \(detailEnergy / flatEnergy)")
    }

    private static func makeGraySurface(size: CGSize, value: UInt8, checker: Bool = false) -> CGImage {
        let width = Int(size.width), height = Int(size.height)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let tone: UInt8 = checker ? ((x / 3 + y / 3).isMultiple(of: 2) ? 48 : 208) : value
                let i = (y * width + x) * 4
                pixels[i] = tone; pixels[i + 1] = tone; pixels[i + 2] = tone
            }
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
                .union(.byteOrder32Little), provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)!
    }

    private static func checkSettings() throws {
        try require(MemoryLayout<VortexUniforms>.stride == 112, "CPU 与 Metal 参数布局必须一致")
        try require(Set(EffectParameter.all.map(\.id)).count == EffectParameter.all.count, "设置参数的保存键必须唯一")
        let suite = "studio.vortex.settings-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        try require(EffectSettings.load(from: defaults) == .defaults, "首次运行应保留当前效果的默认值")
        defaults.set(Float(0.37), forKey: "reliefStrength")
        try require(abs(EffectSettings.load(from: defaults).reliefStrength - 0.37) < 0.001, "应迁移旧菜单中保存的立体感强度")
        var edited = EffectSettings.defaults
        for parameter in EffectParameter.all {
            edited[keyPath: parameter.keyPath] = parameter.range.lowerBound
                + (parameter.range.upperBound - parameter.range.lowerBound) * 0.63
        }
        edited.adaptiveRelief = false
        edited = edited.normalized()
        edited.save(to: defaults)
        try require(EffectSettings.load(from: defaults) == edited, "所有效果参数和自适应开关都应持久保存")
        var invalid = edited
        invalid.ballDiameter = -.infinity
        invalid.motionSpeed = 50
        invalid.ballRise = -1
        invalid.foldCount = 11.8
        let safe = invalid.normalized()
        try require(safe.ballDiameter == EffectSettings.defaults.ballDiameter && safe.motionSpeed == 2.5
            && safe.ballRise == 0.025 && safe.foldCount == 12, "非法或越界设置应安全恢复、限幅和取整")
        EffectSettings.defaults.save(to: defaults)
        try require(EffectSettings.load(from: defaults) == .defaults, "恢复默认值后应正确保存")
        var slow = VortexMotion(size: SIMD2(1440, 900), seed: 7)
        var fast = VortexMotion(size: SIMD2(1440, 900), seed: 7, speedFactor: 2)
        for _ in 0..<60 { slow.step(1.0 / 60.0) }
        for _ in 0..<30 { fast.step(1.0 / 60.0) }
        try require(simd_length(slow.center - fast.center) < 0.02, "移动速度应改变同一条曲线的推进速率")
        let position = fast.center, velocity = fast.velocity
        fast.configure(speed: 0, bend: 2)
        try require(fast.center == position && fast.velocity == velocity, "修改运动设置不得跳变位置或速度")
        for _ in 0..<600 { fast.step(1.0 / 60.0) }
        try require(simd_length(fast.velocity) < 0.01 && fast.age > 10, "移动速度为 0 时应平滑停下且特效时间继续")
        print("PASS: \(EffectParameter.all.count) settings persisted, legacy migration, safe limits, defaults restore, smooth speed changes")
    }

    private static func checkConfiguredRendering() throws {
        let size = CGSize(width: 720, height: 450)
        let center = SIMD2<Float>(360.5, 225.5)
        let image = makeGraySurface(size: size, value: 154)
        var settings = EffectSettings.defaults
        settings.ballDiameter = 0.90
        settings.ballHeight = 0.80
        settings.foldStrength = 0
        settings.ballRise = 0.05
        settings.ballRecovery = 2
        let renderer = try VortexRenderer(size: size, demoImage: image, effect: .ball, settings: settings)
        try renderer.advanceOffscreen(time: 0, duration: 0.8, center: center)
        let a = try renderer.sampleField(at: center)
        let b = try renderer.sampleField(at: center + SIMD2(32, 0))
        let peak = a.x + a.w, side = b.x + b.w
        let measuredRadius = 32 / sqrt(1 - pow(side / peak, 1.0 / 3.0))
        let expectedRadius: Float = 450 * 0.34 * 0.85 * settings.ballDiameter
        let expectedHeight: Float = 450 * 0.34 * 0.85 * 0.58 * settings.ballHeight
        try require(abs(measuredRadius - expectedRadius) < 0.05 && abs(peak - expectedHeight) < 0.05,
                    "设置中的直径和高度必须独立传入实际 GPU 高度场")
        let outside = try renderer.sampleField(at: center + SIMD2(expectedRadius * 1.1, 0))
        try require(outside.w + outside.x == 0, "褶皱强度为 0 时应关闭外围布褶")
        settings.ballRise = 0.20
        renderer.settings = settings
        try renderer.advanceOffscreen(time: 0, duration: 0.10, center: center, resetHistory: true)
        let raised = try renderer.sampleField(at: center)
        let raisedHeight = raised.x + raised.w
        try require(abs(raisedHeight / expectedHeight - (1 - exp(-0.5))) < 0.002, "顶起响应时间应实际控制高度变化")
        try renderer.advanceOffscreen(time: 0.1, duration: 0.5, center: SIMD2(640.5, 225.5))
        let falling = try renderer.sampleField(at: center)
        try require(abs((falling.x + falling.w) / raisedHeight - exp(-0.9)) < 0.002,
                    "回落时间应实际控制原位置布面的恢复速度")
        let scene = try VortexRenderer(size: DemoScene.size, demoImage: DemoScene.makeImage(), effect: .ball)
        let baseline = bytes(try scene.renderOffscreen(time: 0, strength: 0))
        var disabled = EffectSettings.defaults
        disabled.ballBlur = 0
        disabled.ballWarp = 0
        disabled.reliefLimit = 0
        scene.settings = disabled
        try scene.advanceOffscreen(time: 0, duration: 0.4, resetHistory: true)
        let unchanged = bytes(try scene.renderOffscreen(time: 0.4))
        var error = 0
        for i in baseline.indices { error = max(error, abs(Int(baseline[i]) - Int(unchanged[i]))) }
        try require(error <= 1, "关闭模糊、扭曲和明暗时应呈现原始图像")
        settings = .defaults
        settings.vortexSize = 1.5
        settings.vortexSpin = 0
        settings.vortexPull = 0
        let vortex = try VortexRenderer(size: size, demoImage: image, settings: settings)
        try vortex.advanceOffscreen(time: 0, duration: 0.3, center: center)
        let field = try vortex.sampleField(at: center + SIMD2(450 * 0.34 * 1.8, 0))
        try require(field.z > 0.95 && abs(field.x) + abs(field.y) < 0.001,
                    "涡流范围、旋转和吸入设置应实际进入 GPU 流场")
        print("PASS: GPU-configured diameter/height, fold switch, rise/settling times, blur/warp/tone switches, vortex range and rates")
    }

    private static func makeRotationMarker(size: CGSize) -> CGImage {
        let width = Int(size.width), height = Int(size.height)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let angle = atan2(Float(y) - Float(height) * 0.48, Float(x) - Float(width) * 0.56)
                let value = UInt8(12 + 205 * exp(-pow(angle / 0.14, 2)))
                let offset = (y * width + x) * 4
                pixels[offset] = value
                pixels[offset + 1] = value
                pixels[offset + 2] = value
            }
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
                .union(.byteOrder32Little), provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)!
    }

    private static func markerAngle(_ image: CGImage, radius: Float) throws -> Float {
        let pixels = bytes(image)
        let distance = Float(image.height) * 0.34 * radius
        let center = SIMD2(Float(image.width) * 0.56, Float(image.height) * 0.48)
        var moment = SIMD2<Float>.zero
        var weightSum: Float = 0
        for i in 0..<1440 {
            let angle = Float(i) * 2 * .pi / 1440
            let direction = SIMD2<Float>(cos(angle), sin(angle))
            let point = center + direction * distance
            let offset = (Int(point.y.rounded()) * image.width + Int(point.x.rounded())) * 4
            let weight = max(0, Float(pixels[offset + 2]) / 255 - 0.30)
            moment += direction * weight
            weightSum += weight
        }
        try require(weightSum > 1, "旋转方向测试未检测到角度标记")
        return atan2(moment.y, moment.x)
    }

    private static func bytes(_ image: CGImage) -> [UInt8] {
        let data = image.dataProvider!.data! as Data
        return Array(data)
    }

    private static func save(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw VortexError.unavailable("无法写入预览图片。")
        }
        CGImageDestinationAddImage(destination, image, nil)
        try require(CGImageDestinationFinalize(destination), "写入 PNG 失败")
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw VortexError.unavailable(message) }
    }
}
