//
//  PlaylistDetailViewController_V35.swift
//  unusable_app
//
//  V35: Native playlist browser — widescreen 16:9 VideoCell_V35 sizing,
//  ranked thumbnail prefetching, pull-to-refresh, and clean empty/error states.
//

import UIKit

typealias PlaylistDetailViewController_V33 = PlaylistDetailViewController_V35
typealias PlaylistDetailViewController_V29 = PlaylistDetailViewController_V35

final class PlaylistDetailViewController_V35: UIViewController {
    var playlist: AccountPlaylist!

    private var videos: [Video] = []
    private var collectionView: UICollectionView!
    private let refreshControl = UIRefreshControl()

    private let closeButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        var cfg = UIButton.Configuration.filled()
        cfg.image = UIImage(systemName: "xmark")
        cfg.baseBackgroundColor = .secondarySystemBackground
        cfg.baseForegroundColor = .label
        cfg.cornerStyle = .capsule
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        b.configuration = cfg
        b.accessibilityLabel = "Fermer"
        return b
    }()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.numberOfLines = 2
        l.font = .systemFont(ofSize: 20, weight: .bold)
        l.adjustsFontForContentSizeCategory = true
        l.textColor = .label
        return l
    }()

    private let statusLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.numberOfLines = 0
        l.textAlignment = .center
        l.font = .preferredFont(forTextStyle: .body)
        l.adjustsFontForContentSizeCategory = true
        l.textColor = .secondaryLabel
        l.text = "Chargement de la playlist…"
        return l
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        titleLabel.text = playlist?.title ?? "Playlist"
        setupViews()
        loadVideos()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        guard let layout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout else { return }
        let columns: CGFloat = traitCollection.horizontalSizeClass == .compact ? 2 : 3
        let inset: CGFloat = 14
        let spacing: CGFloat = 10
        let width = floor((collectionView.bounds.width - inset * 2 - spacing * (columns - 1)) / columns)
        guard width > 0 else { return }
        layout.itemSize = CGSize(width: width, height: VideoCell.preferredHeight(forWidth: width))
        layout.invalidateLayout()
    }

    private func setupViews() {
        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = 12
        layout.minimumInteritemSpacing = 10
        layout.sectionInset = UIEdgeInsets(top: 4, left: 14, bottom: 24, right: 14)

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)

        refreshControl.tintColor = .systemOrange
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        view.addSubview(titleLabel)
        view.addSubview(closeButton)
        view.addSubview(statusLabel)
        view.addSubview(collectionView)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -12),

            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            closeButton.widthAnchor.constraint(equalToConstant: 40),
            closeButton.heightAnchor.constraint(equalToConstant: 40),

            collectionView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            statusLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])

        closeButton.addTarget(self, action: #selector(closeTap), for: .touchUpInside)
    }

    @objc private func closeTap() {
        ThemeManager.shared.haptic()
        dismiss(animated: true)
    }

    @objc private func onRefresh() {
        loadVideos()
    }

    private func loadVideos() {
        let fallbackURL = (playlist?.id).map { "https://www.pornhub.com/playlist/\($0)" } ?? ""
        let targetURL = (playlist?.url.isEmpty == false) ? playlist!.url : fallbackURL
        guard !targetURL.isEmpty else {
            refreshControl.endRefreshing()
            statusLabel.isHidden = false
            statusLabel.text = "Lien de playlist indisponible."
            return
        }
        if videos.isEmpty {
            statusLabel.isHidden = false
            statusLabel.text = "Chargement de la playlist…"
        }
        Task { [weak self] in
            guard let self = self else { return }
            do {
                let loaded = try await ModernAPIService.shared.playlistVideos(url: targetURL)
                await MainActor.run {
                    self.refreshControl.endRefreshing()
                    self.videos = loaded
                    self.statusLabel.isHidden = !loaded.isEmpty
                    self.statusLabel.text = loaded.isEmpty ? "Aucune vidéo dans cette playlist." : nil
                    self.collectionView.reloadData()
                }
            } catch {
                await MainActor.run {
                    self.refreshControl.endRefreshing()
                    self.statusLabel.isHidden = false
                    self.statusLabel.text = error.localizedDescription
                }
            }
        }
    }

    private func presentVideo(_ video: Video) {
        guard ModernAPIService.shared.isVideoAllowed(video) else { return }
        ThemeManager.shared.haptic()
        let detail = VideoDetailViewController()
        detail.video = video
        detail.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            detail.sheetPresentationController?.detents = [.large()]
            detail.sheetPresentationController?.prefersGrabberVisible = true
            detail.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(detail, animated: true)
    }
}

extension PlaylistDetailViewController_V35: UICollectionViewDataSource, UICollectionViewDelegate {
    func collectionView(_ cv: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        videos.count
    }

    func collectionView(_ cv: UICollectionView, cellForItemAt ip: IndexPath) -> UICollectionViewCell {
        let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
        cell.configure(with: videos[ip.item])
        return cell
    }

    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        presentVideo(videos[ip.item])
    }
}

extension PlaylistDetailViewController_V35: UICollectionViewDataSourcePrefetching {
    func collectionView(_ cv: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths where ip.item < videos.count {
            let video = videos[ip.item]
            if let url = VideoCell.rankedThumbnailURLs(for: video).first {
                NativeImageLoader.shared.prefetch(with: url)
            }
        }
    }
}
