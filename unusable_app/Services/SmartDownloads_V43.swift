//
//  SmartDownloads_V43.swift
//  unusable_app
//
//  V43 (bêta) : briques du moteur de téléchargement « intelligent » (100 % natif, sans
//  dépendance — sessions d'arrière-plan Apple + Network.framework) :
//    - `PlaybackActivity`        : sait si une vidéo est en cours de lecture (lecteur, Shorties)
//                                  et si elle a du mal à charger (mise en mémoire tampon).
//    - `DownloadNetworkMonitor`  : Wi-Fi / cellulaire / mode données réduites / hors ligne.
//    - `DownloadThroughput`      : débit réellement observé (fenêtre glissante).
//    - `SmartDownloadPolicy`     : décide combien de téléchargements tournent, et à quelle
//                                  priorité, selon la lecture en cours et la connexion.
//    - Préférences V43 (comportement pendant la lecture, reprise automatique).
//
//  Le moteur lui-même (reprise après coupure / erreur / fermeture forcée de l'app) est
//  dans `OfflineDownloads_V43.swift`.
//
//  Remarque technique : une session d'arrière-plan iOS ne permet pas de fixer un débit
//  en octets/s. « Ralentir » = un seul téléchargement à la fois en priorité basse
//  (la vidéo regardée passe avant) ; « pause » = tâches suspendues puis relancées.
//

import AVFoundation
import Foundation
import Network
import UIKit

extension Notification.Name {
    static let playbackActivityChanged = Notification.Name("playbackActivityChanged_V43")
    static let downloadNetworkChanged = Notification.Name("downloadNetworkChanged_V43")
}

// MARK: - Préférences

enum DownloadPlaybackPolicy: String, CaseIterable {
    /// Ralentit sur une bonne connexion, met en pause sur une connexion faible / cellulaire.
    case automatic
    /// Toujours un seul téléchargement, priorité basse.
    case slowDown
    /// Toujours en pause pendant la lecture.
    case pause
    /// Aucun changement.
    case keepGoing

    var title: String {
        switch self {
        case .automatic: return "Automatique (selon la connexion)"
        case .slowDown: return "Ralentir"
        case .pause: return "Mettre en pause"
        case .keepGoing: return "Ne rien changer"
        }
    }

    var shortTitle: String {
        switch self {
        case .automatic: return "Auto"
        case .slowDown: return "Ralentir"
        case .pause: return "Pause"
        case .keepGoing: return "Continuer"
        }
    }

    var detail: String {
        switch self {
        case .automatic: return "Wi-Fi rapide : un seul téléchargement en priorité basse. Connexion faible, cellulaire ou vidéo qui charge : pause, reprise à la fin de la lecture."
        case .slowDown: return "Un seul téléchargement à la fois, en priorité basse, pendant la lecture."
        case .pause: return "Tous les téléchargements sont suspendus pendant la lecture puis reprennent seuls."
        case .keepGoing: return "Les téléchargements continuent normalement."
        }
    }
}

extension AppSettings {
    private enum V43DownloadKeys {
        static let playbackPolicy = "v43.downloadPlaybackPolicy"
        static let autoRetry = "v43.downloadAutoRetry"
    }

    var downloadPlaybackPolicy: DownloadPlaybackPolicy {
        get {
            let raw = UserDefaults.standard.string(forKey: V43DownloadKeys.playbackPolicy) ?? ""
            return DownloadPlaybackPolicy(rawValue: raw) ?? .automatic
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: V43DownloadKeys.playbackPolicy)
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .didUpdateAppSettings, object: nil)
                NotificationCenter.default.post(name: .playbackActivityChanged, object: nil)
            }
        }
    }

    /// Relance automatique après une coupure réseau, une erreur ou la fermeture de l'app.
    var downloadAutoRetry: Bool {
        get {
            if UserDefaults.standard.object(forKey: V43DownloadKeys.autoRetry) == nil { return true }
            return UserDefaults.standard.bool(forKey: V43DownloadKeys.autoRetry)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: V43DownloadKeys.autoRetry)
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .didUpdateAppSettings, object: nil)
            }
        }
    }
}

// MARK: - Lecture en cours

/// Écrans de lecture visibles (lecteur plein écran, Shorties). Thread principal.
final class PlaybackActivity {
    static let shared = PlaybackActivity()

    private var tokens: [ObjectIdentifier: Date] = [:]
    private(set) var lastStall: Date?
    private var stallResetWork: DispatchWorkItem?
    /// Débit jugé trop faible pendant cette séance de lecture (évite les va-et-vient).
    var lowBandwidthVerdict = false

    private init() {}

    var isPlaying: Bool {
        guard !tokens.isEmpty else { return false }
        return UIApplication.shared.applicationState != .background
    }

    /// La vidéo regardée a eu du mal à charger récemment (moins de 45 s).
    var recentlyStalled: Bool {
        guard let d = lastStall else { return false }
        return Date().timeIntervalSince(d) < 45
    }

    func begin(_ owner: AnyObject) {
        let key = ObjectIdentifier(owner)
        guard tokens[key] == nil else { return }
        tokens[key] = Date()
        post()
    }

    func end(_ owner: AnyObject) {
        guard tokens.removeValue(forKey: ObjectIdentifier(owner)) != nil else { return }
        if tokens.isEmpty {
            lastStall = nil
            lowBandwidthVerdict = false
        }
        post()
    }

    /// Appelé par le lecteur quand la vidéo se met en mémoire tampon (après le démarrage).
    func reportStall() {
        guard !tokens.isEmpty else { return }
        let first = !recentlyStalled
        lastStall = Date()
        if first { post() }
        stallResetWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.post() }
        stallResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 46, execute: work)
    }

    private func post() {
        NotificationCenter.default.post(name: .playbackActivityChanged, object: nil)
    }
}

/// Détecte une vraie mise en mémoire tampon (> 2 s après le début de la lecture),
/// en ignorant le chargement initial et les petits sauts. Thread principal.
final class PlaybackStallDetector {
    private var hasPlayed = false
    private var work: DispatchWorkItem?

    func reset() {
        hasPlayed = false
        work?.cancel()
        work = nil
    }

    func update(_ status: AVPlayer.TimeControlStatus) {
        switch status {
        case .playing:
            hasPlayed = true
            work?.cancel()
            work = nil
        case .waitingToPlayAtSpecifiedRate:
            guard hasPlayed, work == nil else { return }
            let w = DispatchWorkItem { [weak self] in
                self?.work = nil
                PlaybackActivity.shared.reportStall()
            }
            work = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
        default:
            work?.cancel()
            work = nil
        }
    }
}

// MARK: - Réseau

final class DownloadNetworkMonitor {
    static let shared = DownloadNetworkMonitor()

    enum Kind: String { case none, wifi, wired, cellular, other }

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "v43.download.network")
    private var started = false

    private(set) var isConnected = true
    private(set) var kind: Kind = .other
    private(set) var isExpensive = false
    private(set) var isConstrained = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            let kind: Kind
            if !connected {
                kind = .none
            } else if path.usesInterfaceType(.wifi) {
                kind = .wifi
            } else if path.usesInterfaceType(.wiredEthernet) {
                kind = .wired
            } else if path.usesInterfaceType(.cellular) {
                kind = .cellular
            } else {
                kind = .other
            }
            let expensive = path.isExpensive
            let constrained = path.isConstrained
            DispatchQueue.main.async {
                guard let self = self else { return }
                let wasConnected = self.isConnected
                let changed = wasConnected != connected || self.kind != kind
                    || self.isExpensive != expensive || self.isConstrained != constrained
                self.isConnected = connected
                self.kind = kind
                self.isExpensive = expensive
                self.isConstrained = constrained
                if changed {
                    NotificationCenter.default.post(name: .downloadNetworkChanged, object: !wasConnected && connected)
                }
            }
        }
        monitor.start(queue: queue)
    }

    /// Connexion confortable : Wi-Fi / filaire, non limitée, ni « données réduites ».
    var isGoodConnection: Bool {
        guard isConnected, !isExpensive, !isConstrained else { return false }
        return kind == .wifi || kind == .wired
    }

    var label: String {
        guard isConnected else { return "Hors ligne" }
        var s: String
        switch kind {
        case .wifi: s = "Wi-Fi"
        case .wired: s = "Filaire"
        case .cellular: s = "Cellulaire"
        default: s = "Connecté"
        }
        if isConstrained { s += " · données réduites" }
        return s
    }
}

// MARK: - Débit observé

final class DownloadThroughput {
    static let shared = DownloadThroughput()

    private var samples: [(Date, Int64)] = []
    private let window: TimeInterval = 8

    private init() {}

    /// Thread principal (délégués URLSession sur la file principale).
    func add(_ bytes: Int64) {
        let now = Date()
        samples.append((now, bytes))
        if samples.count > 400 { samples.removeFirst(samples.count - 400) }
        samples.removeAll { now.timeIntervalSince($0.0) > window }
    }

    /// Octets par seconde sur les dernières secondes (nil si trop peu de données).
    var bytesPerSecond: Double? {
        let now = Date()
        let recent = samples.filter { now.timeIntervalSince($0.0) <= window }
        guard let first = recent.first, recent.count >= 3 else { return nil }
        let span = max(1, now.timeIntervalSince(first.0))
        return Double(recent.reduce(Int64(0)) { $0 + $1.1 }) / span
    }

    var label: String? {
        guard let b = bytesPerSecond, b > 0 else { return nil }
        return "\(OfflineFormat.bytes(Int64(b)))/s"
    }
}

// MARK: - Politique

struct SmartDownloadPolicy {
    /// Nombre maximal de téléchargements actifs en même temps.
    let maxConcurrent: Int
    let lowPriority: Bool
    /// Texte affiché sur les téléchargements actifs (nil = rien).
    let runningNote: String?
    /// Texte affiché sur les téléchargements suspendus par le moteur.
    let heldNote: String

    static let normalConcurrency = 3

    static func current() -> SmartDownloadPolicy {
        let net = DownloadNetworkMonitor.shared
        let playback = PlaybackActivity.shared
        let offlineNote: String? = net.isConnected ? nil : "En attente du réseau — reprise automatique"

        guard playback.isPlaying else {
            return SmartDownloadPolicy(maxConcurrent: normalConcurrency, lowPriority: false,
                                       runningNote: offlineNote, heldNote: "En file d'attente")
        }
        let slow = SmartDownloadPolicy(maxConcurrent: 1, lowPriority: true,
                                       runningNote: offlineNote ?? "Ralenti pendant la lecture",
                                       heldNote: "En attente (lecture en cours)")
        let paused = SmartDownloadPolicy(maxConcurrent: 0, lowPriority: true,
                                         runningNote: nil,
                                         heldNote: "En pause pendant la lecture — reprise automatique")
        switch AppSettings.shared.downloadPlaybackPolicy {
        case .keepGoing:
            return SmartDownloadPolicy(maxConcurrent: normalConcurrency, lowPriority: false,
                                       runningNote: offlineNote, heldNote: "En file d'attente")
        case .slowDown:
            return slow
        case .pause:
            return paused
        case .automatic:
            if !net.isGoodConnection || playback.recentlyStalled { return paused }
            // Débit mesuré faible (< ~6 Mbit/s) : la lecture a besoin de toute la bande passante.
            if let bps = DownloadThroughput.shared.bytesPerSecond, bps < 750_000 {
                playback.lowBandwidthVerdict = true
            }
            return playback.lowBandwidthVerdict ? paused : slow
        }
    }
}
