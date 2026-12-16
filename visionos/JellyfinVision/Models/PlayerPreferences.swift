import AVKit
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

    var experience: AVExperienceController.Experience? {
        switch self {
        case .window: return .embedded
        case .theater: return .expanded
        case .immersive:
            if #available(visionOS 26.0, *) {
                return .immersive
            }
            return nil
        }
    }

    init?(experience: AVExperienceController.Experience) {
        switch experience {
        case .embedded:
            self = .window
        case .expanded:
            self = .theater
        case .multiview:
            return nil
        default:
            if #available(visionOS 26.0, *), experience == .immersive {
                self = .immersive
            } else {
                return nil
            }
        }
    }
}

extension AVExperienceController.Experience {
    var displayTitle: String {
        if let preference = PlayerExperiencePreference(experience: self) {
            return preference.title
        }
        switch self {
        case .multiview: return "多视图"
        default: return "视角"
        }
    }

    var displayIcon: String {
        if let preference = PlayerExperiencePreference(experience: self) {
            return preference.icon
        }
        switch self {
        case .multiview: return "rectangle.on.rectangle"
        default: return "eye"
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
