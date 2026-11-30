//
//  PlaybackPrefs_V40.swift
//  unusable_app
//
//  V40: Préférences de lecture avancées :
//    - Pré-téléchargement en tampon sur disque (jusqu'à 1 Go) pour les connexions faibles
//    - Mode connexion faible (qualité plus basse en priorité)
//    - Shorties : vitesse mémorisée, défilement auto, remplissage de l'écran
//

import Foundation

extension AppSettings {

    enum PrebufferLimit: String, CaseIterable {
        case off = "off"
        case mb100 = "100"
        case mb250 = "250"
        case mb500 = "500"
        case gb1 = "1024"

        var bytes: Int {
            switch self {
            case .off: return 0
            case .mb100: return 100 * 1024 * 1024
            case .mb250: return 250 * 1024 * 1024
            case .mb500: return 500 * 1024 * 1024
            case .gb1: return 1024 * 1024 * 1024
            }
        }

        var label: String {
            switch self {
            case .off: return "Désactivé"
            case .mb100: return "100 Mo"
            case .mb250: return "250 Mo"
            case .mb500: return "500 Mo"
            case .gb1: return "1 Go (max)"
            }
        }

        var shortLabel: String {
            switch self {
            case .off: return "Non"
            case .mb100: return "100 Mo"
            case .mb250: return "250 Mo"
            case .mb500: return "500 Mo"
            case .gb1: return "1 Go"
            }
        }
    }

    private enum V40Keys {
        static let prebufferLimit = "v40.prebufferLimit"
        static let lowBandwidthMode = "v40.lowBandwidthMode"
        static let shortiesRate = "v40.shortiesRate"
        static let rememberShortiesRate = "v40.rememberShortiesRate"
        static let shortiesAutoAdvance = "v40.shortiesAutoAdvance"
        static let shortiesFillScreen = "v40.shortiesFillScreen"
        static let shortiesQuality = "v40.shortiesQuality"
        static let playerRate = "v40.playerRate"
    }

    private func v40Notify() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .didUpdateAppSettings, object: nil)
        }
    }

    /// Taille max. du tampon de pré-téléchargement (sur disque). Par défaut : 1 Go.
    var prebufferLimit: PrebufferLimit {
        get {
            let raw = UserDefaults.standard.string(forKey: V40Keys.prebufferLimit) ?? PrebufferLimit.gb1.rawValue
            return PrebufferLimit(rawValue: raw) ?? .gb1
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: V40Keys.prebufferLimit)
            HLSCacheProxy.shared.applyLimitChange()
            v40Notify()
        }
    }

    /// Démarre en qualité réduite (480p) et privilégie la fluidité.
    var lowBandwidthMode: Bool {
        get { UserDefaults.standard.bool(forKey: V40Keys.lowBandwidthMode) }
        set { UserDefaults.standard.set(newValue, forKey: V40Keys.lowBandwidthMode); v40Notify() }
    }

    var rememberShortiesRate: Bool {
        get { UserDefaults.standard.bool(forKey: V40Keys.rememberShortiesRate) }
        set { UserDefaults.standard.set(newValue, forKey: V40Keys.rememberShortiesRate) }
    }

    var shortiesRate: Float {
        get {
            let v = UserDefaults.standard.float(forKey: V40Keys.shortiesRate)
            return v > 0 ? v : 1.0
        }
        set { UserDefaults.standard.set(newValue, forKey: V40Keys.shortiesRate) }
    }

    /// Lecteur principal : vitesse mémorisée (1.0 par défaut).
    var playerRate: Float {
        get {
            let v = UserDefaults.standard.float(forKey: V40Keys.playerRate)
            return v > 0 ? v : 1.0
        }
        set { UserDefaults.standard.set(newValue, forKey: V40Keys.playerRate) }
    }

    /// Passe automatiquement au Shortie suivant à la fin (sinon : lecture en boucle).
    var shortiesAutoAdvance: Bool {
        get { UserDefaults.standard.bool(forKey: V40Keys.shortiesAutoAdvance) }
        set { UserDefaults.standard.set(newValue, forKey: V40Keys.shortiesAutoAdvance) }
    }

    /// Remplir l'écran (rogne légèrement les côtés) ou afficher la vidéo entière.
    var shortiesFillScreen: Bool {
        get {
            if UserDefaults.standard.object(forKey: V40Keys.shortiesFillScreen) == nil { return true }
            return UserDefaults.standard.bool(forKey: V40Keys.shortiesFillScreen)
        }
        set { UserDefaults.standard.set(newValue, forKey: V40Keys.shortiesFillScreen) }
    }

    /// Qualité Shorties : 0 = auto, sinon hauteur cible (1080, 720, 480, 240).
    var shortiesQuality: Int {
        get { UserDefaults.standard.integer(forKey: V40Keys.shortiesQuality) }
        set { UserDefaults.standard.set(newValue, forKey: V40Keys.shortiesQuality) }
    }
}

enum StreamQualityHint {
    /// Extrait la hauteur (ex. 720) depuis une URL CDN du type `.../720P_4000K_123.mp4/master.m3u8`.
    static func height(from url: URL) -> Int {
        let s = url.absoluteString
        guard let regex = try? NSRegularExpression(pattern: "/(\\d{3,4})[Pp]_\\d+K", options: []) else { return 0 }
        let ns = s as NSString
        if let m = regex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 {
            return Int(ns.substring(with: m.range(at: 1))) ?? 0
        }
        return 0
    }

    static func height(fromDetail detail: String) -> Int {
        guard let regex = try? NSRegularExpression(pattern: "(\\d{3,4})p", options: []) else { return 0 }
        let ns = detail as NSString
        if let m = regex.firstMatch(in: detail, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 {
            return Int(ns.substring(with: m.range(at: 1))) ?? 0
        }
        return 0
    }

    /// Réordonne une liste d'URLs pour viser `target` (0 = ordre d'origine).
    static func reorder(_ urls: [URL], target: Int) -> [URL] {
        guard target > 0, urls.count > 1 else { return urls }
        return urls.enumerated().sorted { a, b in
            let ha = height(from: a.element), hb = height(from: b.element)
            let okA = (ha > 0 && ha <= target) ? 1 : 0
            let okB = (hb > 0 && hb <= target) ? 1 : 0
            if okA != okB { return okA > okB }
            if okA == 1 && ha != hb { return ha > hb }
            let da = abs(ha - target), db = abs(hb - target)
            if da != db { return da < db }
            return a.offset < b.offset
        }.map { $0.element }
    }
}
