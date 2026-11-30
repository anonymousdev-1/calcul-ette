//
//  NativeVideoPlayerViewController_V40.swift
//
//  V40: + pré-téléchargement disque (HLSCacheProxy) en 1er essai, mode connexion faible,
//  appui long côté gauche/droit = 2× (glisser ↓ pour verrouiller), appui long centre =
//  menu vitesse personnalisée, vitesses 0,5×→3× dans le menu natif (iOS 16+).
//  unusable_app
//
//  V36: Full-screen 100% native AVPlayerViewController — preserves V33 multi-candidate
//  MP4/HLS + NativeMediaResourceLoader fallback and integrates `AppSettings` playback
//  preferences (`startVideosMuted`, `allowPictureInPicture`, `autoPlayOnOpen`),
//  plus automatic pause when `AppLockManager` locks the app.
//

import AVFoundation
import AVKit
import UIKit

extension Notification.Name {
    static let didEngageAppLock = Notification.Name("didEngageAppLock")
}

final class NativeVideoPlayerViewController: AVPlayerViewController, UIGestureRecognizerDelegate {
    private struct Attempt {
        let url: URL
        let detail: String
        let referer: String
        let useResourceLoader: Bool
    }

    private let attempts: [Attempt]
    private var currentAttemptIndex = 0
    private var activeLoader: NativeMediaResourceLoader?
    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var stallWorkItem: DispatchWorkItem?
    private var didReportTerminalFailure = false
    private var didStartPlaying = false
    private var collectedErrors: [String] = []

    var onFailure: ((String?) -> Void)?

    // V40 : vitesse
    private let speedPill = SpeedBoostPillView()
    private var baseRate: Float = 1.0
    private var boostActive = false
    private var boostRate: Float = 2.0
    private var boostStartY: CGFloat = 0
    private var boostLockedThisGesture = false
    private var effectiveRate: Float { boostActive ? boostRate : baseRate }

    init(candidates: [ModernAPIService.StreamCandidate]) {
        var list: [Attempt] = []
        let ordered: [ModernAPIService.StreamCandidate] = {
            guard AppSettings.shared.lowBandwidthMode else { return candidates }
            return candidates.enumerated().sorted { a, b in
                let ha = StreamQualityHint.height(fromDetail: a.element.detail)
                let hb = StreamQualityHint.height(fromDetail: b.element.detail)
                let okA = (ha > 0 && ha <= 480) ? 1 : 0
                let okB = (hb > 0 && hb <= 480) ? 1 : 0
                if okA != okB { return okA > okB }
                if okA == 1 && ha != hb { return ha > hb }
                return a.offset < b.offset
            }.map { $0.element }
        }()
        for c in ordered {
            if c.source == "hls", let proxied = HLSCacheProxy.shared.proxiedURL(for: c.url) {
                list.append(Attempt(url: proxied, detail: "\(c.detail) (tampon)", referer: c.referer, useResourceLoader: false))
            }
            list.append(Attempt(url: c.url, detail: c.detail, referer: c.referer, useResourceLoader: false))
            if c.source == "mp4" {
                list.append(Attempt(url: c.url, detail: "\(c.detail) (loader)", referer: c.referer, useResourceLoader: true))
            }
        }
        self.attempts = list
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    convenience init(streamURL: URL, sourceDetail: String = "") {
        let single = ModernAPIService.StreamCandidate(
            url: streamURL,
            source: streamURL.path.lowercased().hasSuffix(".m3u8") ? "hls" : "mp4",
            detail: sourceDetail,
            referer: "https://www.pornhub.com/"
        )
        self.init(candidates: [single])
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        showsPlaybackControls = true
        allowsPictureInPicturePlayback = AppSettings.shared.allowPictureInPicture
        if #available(iOS 16.0, *) {
            let rates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0]
            speeds = rates.map { r in
                AVPlaybackSpeed(rate: r, localizedName: PlaybackSpeedSheetViewController.format(r))
            }
        }
        setupSpeedGestures()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onAppLocked),
            name: .didEngageAppLock,
            object: nil
        )

        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)

        startAttempt(at: 0)
    }

    @objc private func onAppLocked() {
        // Immediately silence & pause playback if the app locks or enters Calculator decoy mode!
        player?.pause()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || parent == nil {
            cleanup()
        }
    }

    private func startAttempt(at index: Int) {
        guard index < attempts.count else {
            finishWithFailure()
            return
        }
        currentAttemptIndex = index
        let attempt = attempts[index]

        statusObservation?.invalidate()
        statusObservation = nil
        stallWorkItem?.cancel()
        stallWorkItem = nil
        activeLoader?.invalidate()
        activeLoader = nil

        let item: AVPlayerItem
        if attempt.useResourceLoader {
            let pair = NativeMediaResourceLoader.playerItem(for: attempt.url, referer: attempt.referer)
            item = pair.0
            activeLoader = pair.1
        } else {
            item = NativeMediaResourceLoader.directPlayerItem(for: attempt.url, referer: attempt.referer)
        }
        item.audioTimePitchAlgorithm = .spectral
        if attempt.url.host == "127.0.0.1" {
            item.preferredForwardBufferDuration = 0
        } else if HLSCacheProxy.shared.isEnabled {
            item.preferredForwardBufferDuration = 120
        }

        if let existingPlayer = player {
            existingPlayer.replaceCurrentItem(with: item)
        } else {
            let avPlayer = AVPlayer(playerItem: item)
            avPlayer.automaticallyWaitsToMinimizeStalling = true
            avPlayer.isMuted = AppSettings.shared.startVideosMuted
            self.player = avPlayer
            observeTimeControl(on: avPlayer)
        }

        let shouldAutoPlay = AppSettings.shared.autoPlayOnOpen

        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.stallWorkItem?.cancel()
                    if shouldAutoPlay {
                        self.player?.play()
                        if abs(self.effectiveRate - 1.0) > 0.001 { self.player?.rate = self.effectiveRate }
                    }
                case .failed:
                    let base = observedItem.error?.localizedDescription ?? "Échec flux"
                    let loaderDetail = self.activeLoader?.lastFailure ?? ""
                    let combined = [attempt.detail, base, loaderDetail.isEmpty ? nil : loaderDetail]
                        .compactMap { $0 }
                        .filter { !$0.isEmpty }
                        .joined(separator: " · ")
                    self.collectedErrors.append(combined)
                    self.advanceToNextAttempt()
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        let watchdog = DispatchWorkItem { [weak self] in
            guard let self = self, !self.didStartPlaying else { return }
            if self.player?.currentItem?.status == .unknown,
               self.currentAttemptIndex + 1 < self.attempts.count {
                self.collectedErrors.append("\(attempt.detail) · délai dépassé")
                self.advanceToNextAttempt()
            }
        }
        stallWorkItem = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: watchdog)

        if shouldAutoPlay {
            player?.play()
        }
    }

    private func observeTimeControl(on avPlayer: AVPlayer) {
        timeControlObservation?.invalidate()
        timeControlObservation = avPlayer.observe(\.timeControlStatus, options: [.new]) { [weak self] observedPlayer, _ in
            guard observedPlayer.timeControlStatus == .playing else { return }
            DispatchQueue.main.async { [weak self] in
                self?.didStartPlaying = true
                self?.stallWorkItem?.cancel()
            }
        }
    }

    private func advanceToNextAttempt() {
        guard !didReportTerminalFailure else { return }
        let next = currentAttemptIndex + 1
        if next < attempts.count {
            startAttempt(at: next)
        } else {
            finishWithFailure()
        }
    }

    private func finishWithFailure() {
        guard !didReportTerminalFailure else { return }
        didReportTerminalFailure = true
        let summary = collectedErrors.first ?? "Flux vidéo indisponible."
        let callback = onFailure
        cleanup()

        if presentingViewController != nil {
            dismiss(animated: true) {
                callback?(summary)
            }
        } else {
            callback?(summary)
        }
    }

    private func cleanup() {
        NotificationCenter.default.removeObserver(self, name: .didEngageAppLock, object: nil)
        statusObservation?.invalidate()
        statusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        stallWorkItem?.cancel()
        stallWorkItem = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        activeLoader?.invalidate()
        activeLoader = nil
    }


    // MARK: - V40 Vitesse (appui long)

    private func setupSpeedGestures() {
        view.addSubview(speedPill)
        NSLayoutConstraint.activate([
            speedPill.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 54),
            speedPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            speedPill.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -32)
        ])
        speedPill.onTapWhenLocked = { [weak self] in
            ThemeManager.shared.haptic(.light)
            self?.setBaseRate(1.0)
        }

        let lp = UILongPressGestureRecognizer(target: self, action: #selector(onSpeedLongPress(_:)))
        lp.minimumPressDuration = 0.35
        lp.allowableMovement = 10
        lp.cancelsTouchesInView = false
        lp.delegate = self
        view.addGestureRecognizer(lp)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var v: UIView? = touch.view
        while let current = v, current !== view {
            if current is UIControl || current === speedPill { return false }
            v = current.superview
        }
        return true
    }

    @objc private func onSpeedLongPress(_ g: UILongPressGestureRecognizer) {
        let loc = g.location(in: view)
        switch g.state {
        case .began:
            if #available(iOS 16.0, *), let p = player, p.defaultRate > 0, !boostActive {
                baseRate = p.defaultRate
            }
            let fraction = loc.x / max(1, view.bounds.width)
            if fraction < 0.33 || fraction > 0.67 {
                boostActive = true
                boostLockedThisGesture = false
                boostStartY = loc.y
                boostRate = baseRate >= 2.0 ? min(3.0, baseRate + 1.0) : 2.0
                ThemeManager.shared.haptic(.medium)
                applyRate(forcePlay: true)
                view.bringSubviewToFront(speedPill)
                speedPill.show(rate: boostRate, locked: false, hintSwipe: true)
            } else {
                ThemeManager.shared.haptic(.medium)
                presentSpeedSheet()
            }
        case .changed:
            guard boostActive, !boostLockedThisGesture else { return }
            if loc.y - boostStartY > 70 {
                boostLockedThisGesture = true
                baseRate = boostRate
                ThemeManager.shared.notificationHaptic(.success)
                speedPill.show(rate: baseRate, locked: true, hintSwipe: false)
                scheduleCompactPill()
            }
        case .ended, .cancelled, .failed:
            guard boostActive else { return }
            boostActive = false
            applyRate(forcePlay: false)
            if boostLockedThisGesture || abs(baseRate - 1.0) > 0.001 {
                speedPill.show(rate: baseRate, locked: true, hintSwipe: false)
                scheduleCompactPill()
            } else {
                speedPill.hide()
            }
            boostLockedThisGesture = false
        default:
            break
        }
    }

    private func applyRate(forcePlay: Bool) {
        guard let p = player else { return }
        if #available(iOS 16.0, *) {
            p.defaultRate = effectiveRate
        }
        if forcePlay || p.timeControlStatus != .paused {
            p.rate = effectiveRate
        }
    }

    private func setBaseRate(_ r: Float) {
        baseRate = r
        applyRate(forcePlay: false)
        if abs(r - 1.0) > 0.001 {
            view.bringSubviewToFront(speedPill)
            speedPill.show(rate: r, locked: true, hintSwipe: false)
            scheduleCompactPill()
        } else {
            speedPill.hide()
        }
    }

    private func scheduleCompactPill() {
        let r = baseRate
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self = self, !self.boostActive, abs(self.baseRate - r) < 0.001 else { return }
            self.speedPill.compact(rate: r)
        }
    }

    private func presentSpeedSheet() {
        guard presentedViewController == nil else { return }
        let sheet = PlaybackSpeedSheetViewController()
        sheet.currentRate = baseRate
        sheet.onRateChange = { [weak self] r in
            self?.setBaseRate(r)
        }
        let muted = player?.isMuted ?? false
        sheet.options = [
            .init(title: "Son coupé", symbol: "speaker.slash.fill", toggleState: muted) { [weak self] on in
                self?.player?.isMuted = on
            },
            .init(title: "Reculer de 10 s", symbol: "gobackward.10") { [weak self] _ in
                self?.seek(by: -10)
            },
            .init(title: "Avancer de 10 s", symbol: "goforward.10") { [weak self] _ in
                self?.seek(by: 10)
            },
            .init(title: "Avancer de 1 min", symbol: "goforward.60") { [weak self] _ in
                self?.seek(by: 60)
            }
        ]
        present(sheet, animated: true)
    }

    private func seek(by seconds: Double) {
        guard let p = player else { return }
        let now = p.currentTime().seconds
        guard now.isFinite else { return }
        var target = max(0, now + seconds)
        if let d = p.currentItem?.duration.seconds, d.isFinite, d > 0 { target = min(target, d - 0.5) }
        p.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    deinit {
        cleanup()
    }
}
