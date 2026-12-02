import Foundation

enum BuiltInMotionTheme: String, CaseIterable, Identifiable {
    case doublePaw
    case stardust
    case comboFirework

    var id: String { rawValue }

    var title: String {
        switch self {
        case .doublePaw: return "双爪轻跃"
        case .stardust: return "星屑"
        case .comboFirework: return "连击小烟花"
        }
    }

    var previewPart: MotionPart {
        self == .comboFirework ? .head : .paw
    }

    var summary: String {
        switch self {
        case .doublePaw: return "金色爪印轻跃，25% 概率追加一枚玫瑰爪印。"
        case .stardust: return "金色小星向上飘散，35% 概率出现第二颗。"
        case .comboFirework: return "输入时轻爪印，连击时猫头旁绽放三颗金色星星。"
        }
    }

    func url(in bundle: Bundle = .main) throws -> URL {
        guard let url = bundle.url(
            forResource: rawValue,
            withExtension: "cutepower",
            subdirectory: "BuiltInThemes"
        ) else {
            throw MotionThemeError.unreadableTheme
        }
        return url
    }
}

enum BuiltInMotionAsset: String, CaseIterable, Identifiable {
    case rosePaw
    case goldStar

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rosePaw: return "玫瑰爪印"
        case .goldStar: return "金色星星"
        }
    }

    func url(in bundle: Bundle = .main) throws -> URL {
        guard let url = bundle.url(
            forResource: title,
            withExtension: "png",
            subdirectory: "BuiltInAssets"
        ) else {
            throw MotionThemeError.unreadableImage
        }
        return url
    }
}
