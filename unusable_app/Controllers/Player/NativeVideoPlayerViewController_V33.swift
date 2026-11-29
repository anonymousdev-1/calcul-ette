//
//  NativeVideoPlayerViewController_V33.swift
//  unusable_app
//
//  V33: Full-screen 100% native AVPlayerViewController.
//  Fixes:
//    - Tries direct native AVURLAsset headers first, then seamlessly falls back
//      to streaming NativeMediaResourceLoader and alternate MP4/HLS candidates.
//    - Dismisses the player FIRST and invokes `onFailure` inside the dismiss
//      completion handler so UIKit never drops the error alert.
//

import AVFoundation
import AVKit
import UIKit

final class NativeVideoPlayerViewController: AVPlayerViewController {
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

    init(candidates: [ModernAPIService.StreamCandidate]) {
        var list: [Attempt] = []
        for c in candidates {
            // 1) Native CoreMedia direct HTTPS with Referer/Origin/Cookies
            list.append(Attempt(url: c.url, detail: c.detail, referer: c.referer, useResourceLoader: false))
            // 2) Streaming AVAssetResourceLoaderDelegate fallback (for MP4 streams)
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
        allowsPictureInPicturePlayback = true

        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)

        startAttempt(at: 0)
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

        if let existingPlayer = player {
            existingPlayer.replaceCurrentItem(with: item)
        } else {
            let avPlayer = AVPlayer(playerItem: item)
            avPlayer.automaticallyWaitsToMinimizeStalling = true
            self.player = avPlayer
            observeTimeControl(on: avPlayer)
        }

        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.stallWorkItem?.cancel()
                    self.player?.play()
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

        // Guard against an unresponsive CDN node keeping status == .unknown forever.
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

        player?.play()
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
        stallWorkItem?.cancel()
        stallWorkItem = nil
        player?.pause()
        statusObservation?.invalidate()
        statusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        activeLoader?.invalidate()
        activeLoader = nil
    }
}
