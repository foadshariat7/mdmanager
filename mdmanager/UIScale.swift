import SwiftUI
import Observation

/// Interface text size (Settings ▸ Interface text): scales the app's own labels, lists, and sidebar,
/// the macOS counterpart of Dynamic Type. Views read it during layout, so changes apply immediately.
@MainActor @Observable
final class UIScale {
    static let shared = UIScale()

    enum Size: String, CaseIterable, Identifiable {
        case small, standard, large, extraLarge
        var id: Self { self }
        var factor: Double {
            switch self {
            case .small: 0.9
            case .standard: 1.0
            case .large: 1.18
            case .extraLarge: 1.36
            }
        }
        var title: String {
            switch self {
            case .small: String(localized: "Small")
            case .standard: String(localized: "Standard")
            case .large: String(localized: "Large")
            case .extraLarge: String(localized: "Extra Large")
            }
        }
    }

    var size = Size(rawValue: UserDefaults.standard.string(forKey: "interfaceTextSize") ?? "") ?? .standard {
        didSet { UserDefaults.standard.set(size.rawValue, forKey: "interfaceTextSize") }
    }

    func scaled(_ points: CGFloat) -> CGFloat { (points * size.factor).rounded() }
}
