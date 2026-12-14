import Foundation

struct EffectSettings: Equatable {
    var motionSpeed: Float = 1
    var motionBend: Float = 1
    var vortexSize: Float = 1
    var vortexSpin: Float = 1
    var vortexPull: Float = 1
    var vortexRecovery: Float = 1
    var vortexDepth: Float = 0.68
    var ballDiameter: Float = 0.50
    var ballHeight: Float = 1.50
    var ballBlur: Float = 5
    var ballWarp: Float = 1
    var foldStrength: Float = 1
    var foldCount: Float = 11
    var foldSpread: Float = 1.45
    var foldBend: Float = 0.65
    var ballRise: Float = 1.0 / 18.0
    var ballRecovery: Float = 1
    var reliefStrength: Float = 0.60
    var reliefLimit: Float = 0.08
    var adaptiveRelief = true

    static let defaults = EffectSettings()
    private static let storageKey = "effectConstants.v1"

    func normalized() -> EffectSettings {
        var result = self
        for parameter in EffectParameter.all {
            let value = result[keyPath: parameter.keyPath]
            let fallback = Self.defaults[keyPath: parameter.keyPath]
            let bounded = value.isFinite ? min(parameter.range.upperBound, max(parameter.range.lowerBound, value)) : fallback
            result[keyPath: parameter.keyPath] = parameter.integer ? bounded.rounded() : bounded
        }
        return result
    }

    static func load(from defaults: UserDefaults = .standard) -> EffectSettings {
        var result = Self.defaults
        // Retain the existing menu slider's saved value on the first upgrade.
        if defaults.object(forKey: "reliefStrength") != nil {
            result.reliefStrength = defaults.float(forKey: "reliefStrength")
        }
        if let data = defaults.data(forKey: storageKey),
           let values = try? JSONDecoder().decode([String: Float].self, from: data) {
            for parameter in EffectParameter.all {
                if let value = values[parameter.id] { result[keyPath: parameter.keyPath] = value }
            }
            if let value = values["adaptiveRelief"] { result.adaptiveRelief = value > 0.5 }
        }
        return result.normalized()
    }

    func save(to defaults: UserDefaults = .standard) {
        let settings = normalized()
        var values: [String: Float] = [:]
        for parameter in EffectParameter.all { values[parameter.id] = settings[keyPath: parameter.keyPath] }
        values["adaptiveRelief"] = settings.adaptiveRelief ? 1 : 0
        if let data = try? JSONEncoder().encode(values) { defaults.set(data, forKey: Self.storageKey) }
        defaults.set(settings.reliefStrength, forKey: "reliefStrength")
    }
}

enum SettingsGroup: String, CaseIterable {
    case motion = "运动"
    case vortex = "涡流"
    case ball = "圆球"
}

struct EffectParameter {
    let id: String
    let title: String
    let group: SettingsGroup
    let keyPath: WritableKeyPath<EffectSettings, Float>
    let range: ClosedRange<Float>
    var scale: Float = 100
    var unit = "%"
    var decimals = 0
    var integer = false
    var hint = ""

    func formatted(_ settings: EffectSettings) -> String {
        String(format: "%.*f", decimals, Double(settings[keyPath: keyPath] * scale))
    }

    static let all: [EffectParameter] = [
        .init(id: "motionSpeed", title: "移动速度", group: .motion, keyPath: \.motionSpeed, range: 0...2.5,
              hint: "0% 时停留原地，特效动画继续运行。"),
        .init(id: "motionBend", title: "转弯幅度", group: .motion, keyPath: \.motionBend, range: 0...2,
              hint: "影响后续曲线；边缘折返仍保持平滑。"),
        .init(id: "vortexSize", title: "影响范围", group: .vortex, keyPath: \.vortexSize, range: 0.4...1.8),
        .init(id: "vortexSpin", title: "旋转速度", group: .vortex, keyPath: \.vortexSpin, range: 0...2.5,
              hint: "保持顺时针旋转；0% 暂停旋转。"),
        .init(id: "vortexPull", title: "吸入强度", group: .vortex, keyPath: \.vortexPull, range: 0...2.5),
        .init(id: "vortexRecovery", title: "拖尾恢复时间", group: .vortex, keyPath: \.vortexRecovery, range: 0.2...3,
              scale: 1, unit: "秒", decimals: 2, hint: "值越大，经过后的水流拖尾保留越久。"),
        .init(id: "vortexDepth", title: "涡心深度", group: .vortex, keyPath: \.vortexDepth, range: 0...0.9,
              hint: "调整涡心的小范围明暗。"),
        .init(id: "ballDiameter", title: "球的直径", group: .ball, keyPath: \.ballDiameter, range: 0.2...1.5,
              hint: "相对初版大小；与凸起高度独立。"),
        .init(id: "ballHeight", title: "凸起高度", group: .ball, keyPath: \.ballHeight, range: 0.2...3,
              hint: "相对初版的绝对高度。"),
        .init(id: "ballBlur", title: "局部模糊", group: .ball, keyPath: \.ballBlur, range: 0...12,
              scale: 1, unit: "点", decimals: 1),
        .init(id: "ballWarp", title: "纹理扭曲", group: .ball, keyPath: \.ballWarp, range: 0...2.5),
        .init(id: "foldStrength", title: "褶皱强度", group: .ball, keyPath: \.foldStrength, range: 0...2),
        .init(id: "foldCount", title: "褶皱数量", group: .ball, keyPath: \.foldCount, range: 4...24,
              scale: 1, unit: "条", integer: true),
        .init(id: "foldSpread", title: "褶皱延伸", group: .ball, keyPath: \.foldSpread, range: 1.10...2,
              hint: "相对球半径，调整球脚周围布褶的延伸范围。"),
        .init(id: "foldBend", title: "褶皱弯曲", group: .ball, keyPath: \.foldBend, range: 0...1.5),
        .init(id: "ballRise", title: "顶起响应时间", group: .ball, keyPath: \.ballRise, range: 0.025...0.5,
              scale: 1, unit: "秒", decimals: 3, hint: "值越小，布面越快跟上圆球。"),
        .init(id: "ballRecovery", title: "回落时间", group: .ball, keyPath: \.ballRecovery, range: 0.2...3,
              scale: 1, unit: "秒", decimals: 2, hint: "经过后回落大部分所需的近似时间。"),
        .init(id: "reliefStrength", title: "立体感强度", group: .ball, keyPath: \.reliefStrength, range: 0...1,
              hint: "与效果菜单中的滑块同步；0% 关闭额外明暗。"),
        .init(id: "reliefLimit", title: "明暗变化上限", group: .ball, keyPath: \.reliefLimit, range: 0...0.12,
              decimals: 1, hint: "满强度下的亮度变化上限，默认 8%。")
    ]
}
