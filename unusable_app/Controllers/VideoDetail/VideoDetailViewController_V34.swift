//
//  VideoDetailViewController_V34.swift
//  unusable_app
//
//  V34: Native video detail — live server-side `isFavourite` state,
//  interactive clickable Star chips, PlaylistPickerViewController_V34,
//  and resilient multi-candidate MP4/HLS playback.
//

import UIKit
import AVKit
import AVFoundation

final class VideoDetailViewController: UIViewController {
    var video: Video!

    private var detailedVideo: Video?
    private var serverFavouriteState: Bool?

    private let scrollView = UIScrollView()
    private let contentView = UIView()
    private let thumbnailView = UIImageView()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let starsScrollView = UIScrollView()
    private let starsStack = UIStackView()
    private let detailLabel = UILabel()
    private let playButton = UIButton(type: .system)
    private let saveButton = UIButton(type: .system)
    private let bookmarkButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private let actionsStack = UIStackView()

    private var currentVideo: Video { detailedVideo ?? video }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            sheetPresentationController?.detents = [.large()]
            sheetPresentationController?.prefersGrabberVisible = true
            sheetPresentationController?.preferredCornerRadius = 24
        }
        setupViews()
        fill(with: currentVideo)
        loadDetailAndWatchState()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            updateButtonColors()
        }
    }

    // MARK: - Layout

    private func setupViews() {
        view.addSubview(scrollView)
        scrollView.addSubview(contentView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        contentView.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(thumbnailView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(metaLabel)
        contentView.addSubview(playButton)
        contentView.addSubview(actionsStack)
        contentView.addSubview(starsScrollView)
        contentView.addSubview(detailLabel)

        thumbnailView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailView.contentMode = .scaleAspectFill
        thumbnailView.clipsToBounds = true
        thumbnailView.backgroundColor = .tertiarySystemGroupedBackground
        thumbnailView.isUserInteractionEnabled = true
        let tapPlay = UITapGestureRecognizer(target: self, action: #selector(onPlayTap))
        thumbnailView.addGestureRecognizer(tapPlay)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 21, weight: .bold)
        titleLabel.numberOfLines = 0
        titleLabel.textColor = .label
        titleLabel.adjustsFontForContentSizeCategory = true

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = .preferredFont(forTextStyle: .footnote)
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.numberOfLines = 2
        metaLabel.textColor = .secondaryLabel

        starsScrollView.translatesAutoresizingMaskIntoConstraints = false
        starsScrollView.showsHorizontalScrollIndicator = false
        starsScrollView.isHidden = true
        starsStack.translatesAutoresizingMaskIntoConstraints = false
        starsStack.axis = .horizontal
        starsStack.spacing = 8
        starsScrollView.addSubview(starsStack)

        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.font = .preferredFont(forTextStyle: .subheadline)
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.numberOfLines = 0
        detailLabel.textColor = .secondaryLabel

        var cfg = UIButton.Configuration.filled()
        cfg.title = "Lire la vidéo"
        cfg.image = UIImage(systemName: "play.fill")
        cfg.imagePadding = 10
        cfg.buttonSize = .large
        cfg.cornerStyle = .large
        cfg.baseBackgroundColor = .systemOrange
        cfg.baseForegroundColor = .white
        playButton.configuration = cfg
        playButton.translatesAutoresizingMaskIntoConstraints = false

        configureActionButton(saveButton, title: "Enregistrer", image: "bookmark")
        configureActionButton(bookmarkButton, title: "Favori", image: "heart")
        configureActionButton(shareButton, title: "Partager", image: "square.and.arrow.up")

        actionsStack.translatesAutoresizingMaskIntoConstraints = false
        actionsStack.axis = .horizontal
        actionsStack.spacing = 10
        actionsStack.distribution = .fillEqually
        actionsStack.addArrangedSubview(saveButton)
        actionsStack.addArrangedSubview(bookmarkButton)
        actionsStack.addArrangedSubview(shareButton)

        var closeCfg = UIButton.Configuration.filled()
        closeCfg.image = UIImage(systemName: "xmark")
        closeCfg.baseBackgroundColor = UIColor.secondarySystemBackground
        closeCfg.baseForegroundColor = .label
        closeCfg.cornerStyle = .capsule
        closeCfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        closeButton.configuration = closeCfg
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.accessibilityLabel = "Fermer"
        view.addSubview(closeButton)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentView.topAnchor.constraint(equalTo: scrollView.topAnchor),
            contentView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            contentView.widthAnchor.constraint(equalTo: scrollView.widthAnchor),

            thumbnailView.topAnchor.constraint(equalTo: contentView.topAnchor),
            thumbnailView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            thumbnailView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            thumbnailView.heightAnchor.constraint(equalTo: thumbnailView.widthAnchor, multiplier: 9.0 / 16.0),

            titleLabel.topAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            playButton.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 18),
            playButton.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            playButton.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            playButton.heightAnchor.constraint(equalToConstant: 50),

            actionsStack.topAnchor.constraint(equalTo: playButton.bottomAnchor, constant: 12),
            actionsStack.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            actionsStack.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            actionsStack.heightAnchor.constraint(equalToConstant: 46),

            starsScrollView.topAnchor.constraint(equalTo: actionsStack.bottomAnchor, constant: 16),
            starsScrollView.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            starsScrollView.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            starsScrollView.heightAnchor.constraint(equalToConstant: 36),

            starsStack.topAnchor.constraint(equalTo: starsScrollView.topAnchor),
            starsStack.leadingAnchor.constraint(equalTo: starsScrollView.leadingAnchor),
            starsStack.trailingAnchor.constraint(equalTo: starsScrollView.trailingAnchor),
            starsStack.bottomAnchor.constraint(equalTo: starsScrollView.bottomAnchor),
            starsStack.heightAnchor.constraint(equalTo: starsScrollView.heightAnchor),

            detailLabel.topAnchor.constraint(equalTo: starsScrollView.bottomAnchor, constant: 14),
            detailLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            detailLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            detailLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -32),

            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            closeButton.widthAnchor.constraint(equalToConstant: 40),
            closeButton.heightAnchor.constraint(equalToConstant: 40)
        ])

        closeButton.addTarget(self, action: #selector(onCloseTap), for: .touchUpInside)
        playButton.addTarget(self, action: #selector(onPlayTap), for: .touchUpInside)
        saveButton.addTarget(self, action: #selector(onSaveTap), for: .touchUpInside)
        bookmarkButton.addTarget(self, action: #selector(onBookmarkTap), for: .touchUpInside)
        shareButton.addTarget(self, action: #selector(onShareTap), for: .touchUpInside)
    }

    private func configureActionButton(_ button: UIButton, title: String, image: String) {
        var cfg = UIButton.Configuration.bordered()
        cfg.title = title
        cfg.image = UIImage(systemName: image)
        cfg.imagePadding = 6
        cfg.buttonSize = .medium
        cfg.cornerStyle = .medium
        cfg.baseForegroundColor = .systemOrange
        button.configuration = cfg
        button.translatesAutoresizingMaskIntoConstraints = false
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.8
    }

    // MARK: - Content

    private func fill(with v: Video) {
        titleLabel.text = v.title ?? "Vidéo"

        var meta: [String] = []
        if let d = v.duration, !d.isEmpty { meta.append(d) }
        if let views = v.views {
            meta.append(views >= 1_000_000 ? String(format: "%.1f M vues", Double(views) / 1_000_000) : "\(views) vues")
        }
        if let r = v.rating, r > 0 {
            if let count = v.ratings, count > 0 {
                meta.append(String(format: "%.0f%% (%d votes)", r, count))
            } else {
                meta.append(String(format: "%.0f%%", r))
            }
        }
        metaLabel.text = meta.joined(separator: " · ")

        // Populate clickable Star chips
        starsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let stars = (v.pornstars ?? []).compactMap { $0.pornstar_name }.filter { !$0.isEmpty }
        starsScrollView.isHidden = stars.isEmpty
        for starName in stars {
            var chipCfg = UIButton.Configuration.tinted()
            chipCfg.title = starName
            chipCfg.image = UIImage(systemName: "star.fill")
            chipCfg.imagePadding = 5
            chipCfg.buttonSize = .small
            chipCfg.cornerStyle = .capsule
            chipCfg.baseForegroundColor = .systemOrange
            chipCfg.baseBackgroundColor = .systemOrange
            let btn = UIButton(configuration: chipCfg, primaryAction: UIAction { [weak self] _ in
                self?.openStarProfile(named: starName)
            })
            starsStack.addArrangedSubview(btn)
        }

        var details: [String] = []
        if let date = v.publish_date, !date.isEmpty { details.append("Publiée le \(date)") }
        let cats = (v.categories ?? []).compactMap { $0.category }.prefix(10)
        if !cats.isEmpty { details.append("Catégories : \(cats.joined(separator: ", "))") }
        let tags = (v.tags ?? []).compactMap { $0.tag_name }.prefix(12)
        if !tags.isEmpty { details.append("Tags : \(tags.joined(separator: ", "))") }
        detailLabel.text = details.isEmpty ? nil : details.joined(separator: "\n\n")

        var candidates: [String] = [v.thumb, v.default_thumb].compactMap { $0 }
        candidates.append(contentsOf: (v.thumbs ?? []).compactMap { $0.src })
        let urls = candidates.compactMap { URL(string: $0) }
        if !urls.isEmpty {
            thumbnailView.setImage(with: urls)
        }
        refreshButtons()
    }

    private func openStarProfile(named starName: String) {
        ThemeManager.shared.haptic()
        let path = ModernAPIService.sanitizeStarURL("", fallbackName: starName)
        let profile = ProfileResult(
            id: path,
            name: starName,
            kind: .pornstars,
            avatarURL: nil,
            videoCountText: nil,
            viewsText: nil,
            path: path
        )
        let vc = ProfileDetailViewController()
        vc.profile = profile
        vc.kind = .pornstars
        vc.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            vc.sheetPresentationController?.detents = [.large()]
            vc.sheetPresentationController?.prefersGrabberVisible = true
            vc.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(vc, animated: true)
    }

    private func loadDetailAndWatchState() {
        let id = currentVideo.videoID
        guard !id.isEmpty else { return }

        Task { [weak self] in
            async let detailTask = try? ModernAPIService.shared.videoDetail(id: id)
            async let stateTask = ModernAPIService.shared.videoWatchState(viewKey: id)
            let (detail, watchState) = await (detailTask, stateTask)

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                if let detail = detail {
                    self.detailedVideo = detail
                    self.fill(with: detail)
                }
                if let watchState = watchState, AccountSession.shared.isLoggedIn, watchState.isLoggedInOnServer {
                    self.serverFavouriteState = watchState.isFavourite
                    self.refreshButtons()
                }
            }
        }
    }

    private func refreshButtons() {
        let v = currentVideo
        let isFav: Bool
        if AccountSession.shared.isLoggedIn, let srv = serverFavouriteState {
            isFav = srv
        } else {
            isFav = UserBookmarks.shared.checkVideoBookmarksContain(v)
        }
        var bm = bookmarkButton.configuration
        bm?.image = UIImage(systemName: isFav ? "heart.fill" : "heart")
        bm?.title = isFav ? "Favori ✓" : "Favori"
        bm?.baseForegroundColor = isFav ? .systemOrange : .label
        bookmarkButton.configuration = bm
        updateButtonColors()
    }

    private func updateButtonColors() {
        let loggedIn = AccountSession.shared.isLoggedIn
        var cfg = saveButton.configuration
        cfg?.title = loggedIn ? "Playlist" : "Enregistrer"
        cfg?.image = UIImage(systemName: loggedIn ? "list.bullet.rectangle" : "bookmark")
        saveButton.configuration = cfg
    }

    // MARK: - Actions

    @objc private func onCloseTap() {
        ThemeManager.shared.haptic()
        dismiss(animated: true)
    }

    @objc private func onPlayTap() {
        ThemeManager.shared.haptic(.medium)
        let v = currentVideo
        var loadingCfg = playButton.configuration
        loadingCfg?.showsActivityIndicator = true
        playButton.configuration = loadingCfg
        playButton.isEnabled = false

        Task { [weak self] in
            guard let self = self else { return }
            let resolution = await ModernAPIService.shared.resolveStream(id: v.videoID)
            await MainActor.run {
                var cfg = self.playButton.configuration
                cfg?.showsActivityIndicator = false
                self.playButton.configuration = cfg
                self.playButton.isEnabled = true

                if !resolution.candidates.isEmpty {
                    self.presentNativePlayer(candidates: resolution.candidates)
                } else {
                    self.showPlaybackError("Impossible de récupérer le flux vidéo. \(resolution.detail)")
                }
            }
        }
    }

    private func presentNativePlayer(candidates: [ModernAPIService.StreamCandidate]) {
        let controller = NativeVideoPlayerViewController(candidates: candidates)
        controller.onFailure = { [weak self] message in
            self?.showPlaybackError(message)
        }
        present(controller, animated: true)
    }

    private func showPlaybackError(_ message: String?) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: "Lecture impossible",
                                      message: message ?? "Flux vidéo indisponible.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Réessayer", style: .default) { [weak self] _ in
            self?.onPlayTap()
        })
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        present(alert, animated: true)
    }

    @objc private func onSaveTap() {
        ThemeManager.shared.haptic()
        let v = currentVideo

        if AccountSession.shared.isLoggedIn {
            let picker = PlaylistPickerViewController_V34()
            picker.video = v
            picker.onCompleted = { [weak self] msg in
                self?.showToast(msg)
            }
            picker.modalPresentationStyle = .pageSheet
            if #available(iOS 15.0, *) {
                picker.sheetPresentationController?.detents = [.medium(), .large()]
                picker.sheetPresentationController?.prefersGrabberVisible = true
                picker.sheetPresentationController?.preferredCornerRadius = 24
            }
            present(picker, animated: true)
        } else {
            toggleLocalSave(v)
        }
    }

    @objc private func onBookmarkTap() {
        ThemeManager.shared.haptic()
        let v = currentVideo
        guard AccountSession.shared.isLoggedIn else {
            toggleLocalSave(v)
            return
        }
        var loadingCfg = bookmarkButton.configuration
        loadingCfg?.showsActivityIndicator = true
        bookmarkButton.configuration = loadingCfg
        bookmarkButton.isEnabled = false

        Task { [weak self] in
            guard let self = self else { return }
            let result = await ModernAPIService.shared.toggleFavorite(viewKey: v.videoID)
            await MainActor.run {
                var cfg = self.bookmarkButton.configuration
                cfg?.showsActivityIndicator = false
                self.bookmarkButton.configuration = cfg
                self.bookmarkButton.isEnabled = true

                guard result.ok else {
                    self.showToast("Favori impossible : \(result.message)")
                    return
                }
                self.serverFavouriteState = result.added
                if result.added {
                    UserBookmarks.shared.saveVideoToBookmark(video: v)
                } else {
                    UserBookmarks.shared.removeVideoBookmark(video: v)
                }
                self.refreshButtons()
                self.showToast(result.message)
            }
        }
    }

    private func toggleLocalSave(_ v: Video) {
        if UserBookmarks.shared.checkVideoBookmarksContain(v) {
            UserBookmarks.shared.removeVideoBookmark(video: v)
        } else {
            UserBookmarks.shared.saveVideoToBookmark(video: v)
        }
        refreshButtons()
        showToast(UserBookmarks.shared.checkVideoBookmarksContain(v) ? "Ajouté aux vidéos enregistrées" : "Retiré des vidéos enregistrées")
    }

    @objc private func onShareTap() {
        ThemeManager.shared.haptic()
        let v = currentVideo
        guard let url = URL(string: v.url ?? AccountSession.shared.videoURL(for: v.videoID)) else { return }
        let ac = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        ac.popoverPresentationController?.sourceView = shareButton
        present(ac, animated: true)
    }

    private func showToast(_ msg: String) {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = UIColor.black.withAlphaComponent(0.86)
        container.layer.cornerRadius = 14
        container.layer.cornerCurve = .continuous
        container.alpha = 0

        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.text = msg
        l.textColor = .white
        l.font = .preferredFont(forTextStyle: .subheadline)
        l.adjustsFontForContentSizeCategory = true
        l.textAlignment = .center
        l.numberOfLines = 0
        container.addSubview(l)

        view.addSubview(container)
        NSLayoutConstraint.activate([
            l.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            l.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            l.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            l.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            container.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            container.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
            container.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            container.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24)
        ])
        UIView.animate(withDuration: 0.2) { container.alpha = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            UIView.animate(withDuration: 0.2, animations: { container.alpha = 0 }) { _ in
                container.removeFromSuperview()
            }
        }
    }
}
