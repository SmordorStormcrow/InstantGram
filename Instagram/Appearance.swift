import UIKit

/// Light, Dark or Automatic (follows the iPhone). Applies to Kept's own screens and,
/// through the web views, to Instagram itself (Instagram follows the page's colour scheme).
enum Appearance: String, CaseIterable, Identifiable {
    case auto, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Automatic"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var style: UIUserInterfaceStyle {
        switch self {
        case .auto: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }

    static var current: Appearance {
        Appearance(rawValue: UserDefaults.standard.string(forKey: AppSettings.Key.appearance) ?? "") ?? .auto
    }

    /// Applies the saved choice to every window (tabs, sheets, the lock screen, the bar animation)
    /// and every Instagram page. reloadPages: reload Instagram so it redraws in the new colours.
    @MainActor
    static func apply(reloadPages: Bool = false) {
        let style = current.style
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows { window.overrideUserInterfaceStyle = style }
        }
        WebViewStore.shared.applyAppearance(style, reload: reloadPages)
    }
}
