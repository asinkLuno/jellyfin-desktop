import CoreGraphics
import Foundation

enum PlayerExperiencePreference: String, CaseIterable, Identifiable {
    case window
    case theater
    case immersive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .window: return "窗口"
        case .theater: return "剧院"
        case .immersive: return "沉浸式"
        }
    }

    var icon: String {
        switch self {
        case .window: return "macwindow"
        case .theater: return "rectangle.inset.filled"
        case .immersive: return "visionpro"
        }
    }
}

enum PlayerWindowPreset: String, CaseIterable, Identifiable {
    case compact
    case standard
    case large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .compact: return "紧凑 (960×540)"
        case .standard: return "标准 (1280×720)"
        case .large: return "大屏 (1600×900)"
        }
    }

    var size: CGSize {
        switch self {
        case .compact: return CGSize(width: 960, height: 540)
        case .standard: return CGSize(width: 1280, height: 720)
        case .large: return CGSize(width: 1600, height: 900)
        }
    }
}
