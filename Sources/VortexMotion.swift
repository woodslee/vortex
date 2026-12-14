import Foundation
import simd

struct VortexMotion {
    private(set) var center: SIMD2<Float>
    private(set) var velocity: SIMD2<Float>
    private(set) var acceleration: SIMD2<Float> = .zero
    private(set) var edgeTurns = 0
    private var controlPoints: [SIMD2<Float>] = []
    private var controlHeading: Float = 0
    private var segmentProgress: Double = 0
    private var elapsed: Double = 0
    private let segmentDuration: Double
    private var targetSpeed: Double
    private var currentSpeed: Double
    private var speedDerivative: Double = 0
    private var bendFactor: Float
    private var randomState: UInt64
    var age: Float { Float(elapsed) }
    let size: SIMD2<Float>
    let radius: Float

    init(size: SIMD2<Float>, seed: UInt64 = UInt64.random(in: 1...UInt64.max),
         speedFactor: Float = 1, bendFactor: Float = 1) {
        self.size = size
        radius = min(320, min(size.x, size.y) * 0.34)
        center = size * SIMD2<Float>(0.56, 0.48)
        velocity = .zero
        segmentDuration = max(3, Double(min(size.x, size.y)) * 0.36 / 58)
        targetSpeed = Double(speedFactor)
        currentSpeed = Double(speedFactor)
        self.bendFactor = bendFactor
        randomState = seed == 0 ? 1 : seed
        controlHeading = randomUnit() * 2 * .pi
        let offset = SIMD2<Float>(cos(controlHeading), sin(controlHeading))
                   * min(size.x, size.y) * 0.18
        controlPoints = [center - offset, center, center + offset]
        controlPoints.append(nextControlPoint())
        evaluateCurve()
    }

    mutating func step(_ delta: Float) {
        guard delta.isFinite, delta > 0 else { return }
        let dt = Double(min(delta, 0.05))
        elapsed += dt
        let previousSpeed = currentSpeed
        let decay = exp(-dt * 5)
        currentSpeed = targetSpeed + (previousSpeed - targetSpeed) * decay
        speedDerivative = -5 * (currentSpeed - targetSpeed)
        segmentProgress += (targetSpeed * dt + (previousSpeed - targetSpeed) * (1 - decay) / 5) / segmentDuration
        while segmentProgress >= 1 {
            segmentProgress -= 1
            controlPoints.removeFirst()
            controlPoints.append(nextControlPoint())
        }
        evaluateCurve()
    }

    mutating func configure(speed: Float, bend: Float) {
        targetSpeed = Double(max(0, min(2.5, speed)))
        bendFactor = max(0, min(2, bend))
    }

    private mutating func nextControlPoint() -> SIMD2<Float> {
        controlHeading += (randomUnit() - 0.5) * 2.5 * bendFactor
        var direction = SIMD2<Float>(cos(controlHeading), sin(controlHeading))
        let distance = min(size.x, size.y) * (0.30 + randomUnit() * 0.24)
        var point = controlPoints.last! + direction * distance
        let margin = radius * 0.58
        // Reflect future control points, never the displayed position/velocity.
        // The spline rounds these reflections into continuous curved returns.
        for axis in 0..<2 {
            let low = margin
            let high = size[axis] - margin
            while point[axis] < low || point[axis] > high {
                point[axis] = point[axis] < low ? 2 * low - point[axis] : 2 * high - point[axis]
                direction[axis] = -direction[axis]
                edgeTurns += 1
            }
        }
        controlHeading = atan2(direction.y, direction.x)
        return point
    }

    private mutating func evaluateCurve() {
        let t = Float(segmentProgress)
        let s = 1 - t
        let p = controlPoints
        // Uniform cubic B-spline: shared knots preserve position, velocity, and
        // acceleration (C2). Its convex hull keeps the entire path on screen.
        center = (s * s * s * p[0]
            + (3 * t * t * t - 6 * t * t + 4) * p[1]
            + (-3 * t * t * t + 3 * t * t + 3 * t + 1) * p[2]
            + t * t * t * p[3]) / 6
        let derivative = (-s * s * p[0]
            + (3 * t * t - 4 * t) * p[1]
            + (-3 * t * t + 2 * t + 1) * p[2]
            + t * t * p[3]) / 2
        let secondDerivative = s * p[0] + (3 * t - 2) * p[1]
                             + (1 - 3 * t) * p[2] + t * p[3]
        let rate = Float(currentSpeed / segmentDuration)
        velocity = derivative * rate
        acceleration = secondDerivative * rate * rate + derivative * Float(speedDerivative / segmentDuration)
    }

    private mutating func randomUnit() -> Float {
        randomState = randomState &* 6364136223846793005 &+ 1442695040888963407
        return Float(randomState >> 40) / Float(1 << 24)
    }
}
