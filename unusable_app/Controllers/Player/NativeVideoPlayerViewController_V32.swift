//
//  NativeVideoPlayerViewController_V31.swift
//  unusable_app
//
//  V31: full-screen native player. No web view, no external browser.
//  Reports playback failures (with HTTP detail) to the caller.
//

import AVFoundation
import AVKit
import UIKit

final class NativeVideoPlayerViewController: AVPlayerViewController {
    private let streamURL: URL
    private let sourceDetail: String
    private var loader: NativeMediaResourceLoader?
    private var statusObservation: NSKeyValueObservation?

    var onFailure: ((String?) -> Void)?

    init(streamURL: URL, sourceDetail: String = "") {
        self.streamURL = streamURL
        self.sourceDetail = sourceDetail
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        showsPlaybackControls = true
        allowsPictureInPicturePlayback = true

        let (item, loader) = NativeMediaResourceLoader.playerItem(for: streamURL)
        self.loader = loader
        let player = AVPlayer(playerItem: item)
        self.player = player

        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let base = item.error?.localizedDescription ?? "Flux vidéo indisponible"
            let source = self?.sourceDetail ?? ""
            let detail = self?.loader?.lastFailure ?? ""
            let message = [base, source.isEmpty ? nil : source, detail.isEmpty ? nil : detail]
                .compactMap { $0 }.joined(separator: " · ")
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.onFailure?(message)
                self.dismiss(animated: true)
            }
        }

        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        player?.pause()
        statusObservation?.invalidate()
        statusObservation = nil
        loader = nil
    }
}
