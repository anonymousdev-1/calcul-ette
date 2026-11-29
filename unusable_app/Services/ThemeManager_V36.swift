//
//  ThemeManager_V36.swift
//  unusable_app
//
//  V36: Native theme & haptics manager — supports System/Light/Dark appearance,
//  configurable accent colors from `AppSettings`, and user-toggleable haptics.
//

import UIKit

final class ThemeManager {
    static let shared = ThemeManager()
    private init() {}

    enum Mode: String, CaseIterable {
        case system
        case light
        case dark

        var label: String {
            switch self {
            case .system: return "Système"
            case .light: return "Clair"
            case .dark: return "Sombre"
            }
        }
    }

    private let key = "appThemeMode"

    var mode: Mode {
        get { Mode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            apply()
            NotificationCenter.default.post(name: .didUpdateAppSettings, object: nil)
        }
    }

    var isDark: Bool {
        switch mode {
        case .dark: return true
        case .light: return false
        case .system: return UITraitCollection.current.userInterfaceStyle == .dark
        }
    }

    var backgroundColor: UIColor { .systemGroupedBackground }
    var cardColor: UIColor { .secondarySystemGroupedBackground }
    var labelColor: UIColor { .label }
    var secondaryLabelColor: UIColor { .secondaryLabel }
    var accentColor: UIColor { AppSettings.shared.accentChoice.color }

    func apply() {
        let style: UIUserInterfaceStyle = mode == .dark ? .dark : (mode == .light ? .light : .unspecified)
        let accent = accentColor
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows where window.tag != 99_036 {
                // Tag 99_036 is reserved for the OLED-dark Apple Calculator window
                window.overrideUserInterfaceStyle = style
                window.tintColor = accent
            }
        }
    }

    func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard AppSettings.shared.hapticsEnabled else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    func notificationHaptic(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard AppSettings.shared.hapticsEnabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }

    func selectionHaptic() {
        guard AppSettings.shared.hapticsEnabled else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }
}
