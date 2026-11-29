//
//  ThemeManager.swift
//  unusable_app
//
//  V28: Native theme manager - zero dependencies
//

import UIKit

final class ThemeManager {
    static let shared = ThemeManager()
    private init() {}
    
    enum Mode: String { case system, light, dark }
    private let key = "appThemeMode"
    
    var mode: Mode {
        get { Mode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key); apply() }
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
    var accentColor: UIColor { .systemOrange }
    
    func apply() {
        let style: UIUserInterfaceStyle = mode == .dark ? .dark : (mode == .light ? .light : .unspecified)
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first }
            .forEach { $0.overrideUserInterfaceStyle = style }
    }
    
    func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}