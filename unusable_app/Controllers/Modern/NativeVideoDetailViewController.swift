//
//  VideoDetailViewController.swift
//  unusable_app
//
//  V28: Native Video Detail - zero dependencies
//

import UIKit
import AVKit

final class VideoDetailViewController: UIViewController {
    var video: Video!
    private var detailedVideo: Video?
    
    private let scrollView = UIScrollView()
    private let contentView = UIView()
    private let thumbnailView = UIImageView()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let detailLabel = UILabel()
    private let playButton = UIButton(type: .system)
    private let saveButton = UIButton(type: .system)
    private let bookmarkButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)
    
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
        fill(with: video)
        loadDetail()
    }
    
    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            updateButtonColors()
        }
    }
    
    private func setupViews() {
        view.addSubview(scrollView)
        scrollView.addSubview(contentView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        contentView.translatesAutoresizingMaskIntoConstraints = false
        
        contentView.addSubview(thumbnailView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(metaLabel)
        contentView.addSubview(detailLabel)
        contentView.addSubview(playButton)
        contentView.addSubview(saveButton)
        contentView.addSubview(bookmarkButton)
        contentView.addSubview(shareButton)
        
        thumbnailView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailView.contentMode = .scaleAspectFill
        thumbnailView.clipsToBounds = true
        thumbnailView.backgroundColor = .tertiarySystemGroupedBackground
        
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 22, weight: .bold)
        titleLabel.numberOfLines = 0
        titleLabel.textColor = .label
        
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = .preferredFont(forTextStyle: .footnote)
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.numberOfLines = 2
        metaLabel.textColor = .secondaryLabel
        
        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.font = .preferredFont(forTextStyle: .body)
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
        
        var saveCfg = UIButton.Configuration.bordered()
        saveCfg.title = "Enregistrer"
        saveCfg.image = UIImage(systemName: "bookmark")
        saveCfg.imagePadding = 8
        saveCfg.buttonSize = .medium
        saveCfg.cornerStyle = .medium
        saveCfg.baseForegroundColor = .systemOrange
        saveButton.configuration = saveCfg
        saveButton.translatesAutoresizingMaskIntoConstraints = false
        
        var bmCfg = UIButton.Configuration.bordered()
        bmCfg.title = "Favori"
        bmCfg.image = UIImage(systemName: "heart")
        bmCfg.imagePadding = 8
        bmCfg.buttonSize = .medium
        bmCfg.cornerStyle = .medium
        bmCfg.baseForegroundColor = .systemOrange
        bookmarkButton.configuration = bmCfg
        bookmarkButton.translatesAutoresizingMaskIntoConstraints = false
        
        var shareCfg = UIButton.Configuration.bordered()
        shareCfg.title = "Partager"
        shareCfg.image = UIImage(systemName: "square.and.arrow.up")
        shareCfg.imagePadding = 8
        shareCfg.buttonSize = .medium
        shareCfg.cornerStyle = .medium
        shareCfg.baseForegroundColor = .systemOrange
        shareButton.configuration = shareCfg
        shareButton.translatesAutoresizingMaskIntoConstraints = false
        
        view.addSubview(scrollView)
        scrollView.addSubview(contentView)
        
        contentView.addSubview(thumbnailView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(metaLabel)
        contentView.addSubview(detailLabel)
        contentView.addSubview(playButton)
        contentView.addSubview(saveButton)
        contentView.addSubview(bookmarkButton)
        contentView.addSubview(shareButton)
        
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
            thumbnailView.heightAnchor.constraint(equalTo: thumbnailView.widthAnchor, multiplier: 9.0/16.0),
            
            titleLabel.topAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: 20),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            
            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            
            detailLabel.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 16),
            detailLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            detailLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            
            playButton.topAnchor.constraint(equalTo: detailLabel.bottomAnchor, constant: 24),
            playButton.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            playButton.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            playButton.heightAnchor.constraint(equalToConstant: 50),
            
            saveButton.topAnchor.constraint(equalTo: playButton.bottomAnchor, constant: 16),
            saveButton.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            saveButton.widthAnchor.constraint(equalToConstant: 120),
            
            bookmarkButton.topAnchor.constraint(equalTo: playButton.bottomAnchor, constant: 16),
            bookmarkButton.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            bookmarkButton.widthAnchor.constraint(equalToConstant: 110),
            
            shareButton.topAnchor.constraint(equalTo: playButton.bottomAnchor, constant: 16),
            shareButton.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            shareButton.widthAnchor.constraint(equalToConstant: 110),
            
            shareButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -32)
        ])
        
        playButton.addTarget(self, action: #selector(onPlayTap), for: .touchUpInside)
        saveButton.addTarget(self, action: #selector(onSaveTap), for: .touchUpInside)
        bookmarkButton.addTarget(self, action: #selector(onBookmarkTap), for: .touchUpInside)
        shareButton.addTarget(self, action: #selector(onShareTap), for: .touchUpInside)
        
        playButton.accessibilityHint = "Lance la lecture"
        saveButton.accessibilityHint = AccountSession.shared.isLoggedIn ? "Ajoute à une playlist" : "Enregistre localement"
        bookmarkButton.accessibilityHint = "Ajoute/retire des favoris"
        shareButton.accessibilityHint = "Partage la vidéo"
    }
    
    private func updateButtonColors() {
        let loggedIn = AccountSession.shared.isLoggedIn
        saveButton.tintColor = loggedIn ? .systemOrange : .label
        saveButton.setImage(UIImage(systemName: loggedIn ? "list.bullet.rectangle" : "bookmark"), for: .normal)
        var cfg = saveButton.configuration
        cfg?.title = loggedIn ? "Playlist" : "Enregistrer"
        saveButton.configuration = cfg
    }
    
    private func fill(with v: Video) {
        titleLabel.text = v.title ?? "Vidéo"
        
        var meta: [String] = []
        if let d = v.duration, !d.isEmpty { meta.append(d) }
        if let views = v.views {
            meta.append(views >= 1_000_000 ? String(format: "%.1f M vues", Double(views)/1_000_000) : "\(views) vues")
        }
        if let r = v.rating, r.rating > 0 { meta.append(String(format: "Note %.1f", r.rating)) }
        metaLabel.text = meta.joined(separator: " · ")
        
        var details: [String] = []
        if let date = v.publish_date, !date.isEmpty { details.append("Publiée le \(date)") }
        let tags = (v.tags ?? []).compactMap { $0.tag_name }.prefix(10)
        if !tags.isEmpty { details.append("Tags : \(tags.joined(separator: ", "))") }
        let stars = (v.pornstars ?? []).compactMap { $0.pornstar_name }
        if !stars.isEmpty { details.append("Stars : \(stars.joined(separator: ", "))") }
        let cats = (v.categories ?? []).compactMap { $0.category }.prefix(10)
        if !cats.isEmpty { details.append("Catégories : \(cats.joined(separator: ", "))") }
        detailLabel.text = details.joined(separator: "\n")
        
        if let url = URL(string: v.thumb ?? v.default_thumb ?? "") {
            thumbnailView.sd_setImage(with: url, placeholderImage: nil, options: [.continueInBackground, .scaleDownLargeImages])
        }
        
        refreshButtons()
    }
    
    private func loadDetail() {
        guard let id = video.videoID, !id.isEmpty else { return }
        Task { [weak self] in
            let d = try? await ModernAPIService.shared.videoDetail(id: id)
            await MainActor.run { [weak self] in
                guard let self = self, let d = d else { return }
                self.detailedVideo = d
                self.fill(with: d)
            }
        }
    }
    
    private func refreshButtons() {
        let v = detailedVideo ?? video
        let saved = UserBookmarks.shared.checkVideoBookmarksContain(v)
        var bm = bookmarkButton.configuration
        bm?.image = UIImage(systemName: saved ? "heart.fill" : "heart")
        bm?.baseForegroundColor = saved ? .systemOrange : .label
        bookmarkButton.configuration = bm
        updateButtonColors()
    }
    
    @objc private func onPlayTap() {
        ThemeManager.shared.haptic(.medium)
        let player = AVPlayerViewController()
        let v = detailedVideo ?? video
        if let urlStr = v.url, let url = URL(string: urlStr) {
            player.player = AVPlayer(url: url)
            player.modalPresentationStyle = .fullScreen
            present(player, animated: true) { player.player?.play() }
        }
    }
    
    @objc private func onSaveTap() {
        ThemeManager.shared.haptic()
        let v = detailedVideo ?? video
        
        if AccountSession.shared.isLoggedIn {
            guard let id = v.videoID else { return }
            let web = WebViewController()
            web.url = AccountSession.shared.videoURL(for: id)
            web.titleText = "Ajouter à une playlist"
            web.modalPresentationStyle = .pageSheet
            if #available(iOS 15.0, *) { web.sheetPresentationController?.detents = [.large()]; web.sheetPresentationController?.prefersGrabberVisible = true }
            present(web, animated: true)
        } else {
            if UserBookmarks.shared.checkVideoBookmarksContain(v) {
                UserBookmarks.shared.removeVideoBookmark(video: v)
            } else { UserBookmarks.shared.saveVideoToBookmark(video: v) }
            refreshButtons()
            showToast(UserBookmarks.shared.checkVideoBookmarksContain(v) ? "Ajouté aux vidéos enregistrées" : "Retiré des vidéos enregistrées")
        }
    }
    
    @objc private func onBookmarkTap() {
        ThemeManager.shared.haptic()
        let v = detailedVideo ?? video
        if UserBookmarks.shared.checkVideoBookmarksContain(v) { UserBookmarks.shared.removeVideoBookmark(video: v) }
        else { UserBookmarks.shared.saveVideoToBookmark(video: v) }
        refreshButtons()
    }
    
    @objc private func onShareTap() {
        ThemeManager.shared.haptic()
        let v = detailedVideo ?? video
        guard let urlStr = v.url, let url = URL(string: urlStr) else { return }
        let ac = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        ac.popoverPresentationController?.sourceView = shareButton
        present(ac, animated: true)
    }
    
    private func showToast(_ msg: String) {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.text = msg; l.textColor = .white
        l.backgroundColor = UIColor.black.withAlphaComponent(0.85)
        l.font = .preferredFont(forTextStyle: .subheadline)
        l.adjustsFontForContentSizeCategory = true
        l.textAlignment = .center
        l.layer.cornerRadius = 12; l.clipsToBounds = true
        l.alpha = 0
        
        view.addSubview(l)
        NSLayoutConstraint.activate([
            l.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            l.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
            l.widthAnchor.constraint(greaterThanOrEqualToConstant: 180),
            l.heightAnchor.constraint(equalToConstant: 44),
            l.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 40),
            l.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -40)
        ])
        UIView.animate(withDuration: 0.2) { l.alpha = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            UIView.animate(withDuration: 0.2, animations: { l.alpha = 0 }) { _ in l.removeFromSuperview() }
        }
    }
}