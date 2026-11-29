//
//  AccountTabsViewController_V35.swift
//  unusable_app
//
//  V35: Native account hub (`Favoris` | `Historique` | `Playlists` | `Abonnements`) —
//  fixes Abonnements retrieval & pagination across all 3 Pornhub sub-tabs, upgrades
//  PlaylistCell to 16:9 widescreen thumbnails, uses responsive 16:9 VideoCell_V35
//  grid sizing, and prefetches both video covers and subscription avatars.
//

import UIKit

final class AccountTabsViewController: UIViewController {
    var presetSectionIndex: Int? = 0
    var screenTitle: String?

    private let segmented = UISegmentedControl(items: ["Favoris", "Historique", "Playlists", "Abonnements"])
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private let refreshControl = UIRefreshControl()
    private let statusLabel = UILabel()
    private let loginButton = UIButton(type: .system)

    private var videos: [Video] = []
    private var playlists: [AccountPlaylist] = []
    private var subscriptions: [ProfileResult] = []
    private var currentSection = 0
    private var page = 1
    private var sectionGeneration = 0
    private var loading = false
    private var lastPage = false
    private var needsDirtyReload = false

    private var isConnected: Bool {
        AccountSession.shared.isLoggedIn
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        title = screenTitle ?? "Mon compte"
        navigationItem.largeTitleDisplayMode = .never
        setupSegmented()
        setupCollectionView()
        setupStatusViews()
        updateNavigationItem()
        if let idx = presetSectionIndex, idx >= 0, idx < segmented.numberOfSegments {
            segmented.selectedSegmentIndex = idx
            currentSection = idx
        }
        registerNotifications()
        loadSection(reset: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateNavigationItem()
        if needsDirtyReload {
            needsDirtyReload = false
            loadSection(reset: true)
        } else if currentSection == 0 && !isConnected {
            loadSection(reset: true)
        }
    }

    private func registerNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(onSessionChanged), name: .didUpdateAccountSession, object: nil)
        nc.addObserver(self, selector: #selector(onFavoritesChanged), name: .didUpdateAccountFavorites, object: nil)
        nc.addObserver(self, selector: #selector(onPlaylistsChanged), name: .didUpdateAccountPlaylists, object: nil)
        nc.addObserver(self, selector: #selector(onSubscriptionsChanged), name: .didUpdateAccountSubscriptions, object: nil)
    }

    // MARK: - Setup

    private func setupSegmented() {
        segmented.translatesAutoresizingMaskIntoConstraints = false
        segmented.selectedSegmentIndex = 0
        segmented.addTarget(self, action: #selector(onSegmentChanged), for: .valueChanged)
        view.addSubview(segmented)
        NSLayoutConstraint.activate([
            segmented.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            segmented.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            segmented.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            segmented.heightAnchor.constraint(equalToConstant: 36)
        ])
    }

    private func setupCollectionView() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.keyboardDismissMode = .onDrag
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)
        collectionView.register(ProfileCell.self, forCellWithReuseIdentifier: ProfileCell.reuseID)
        collectionView.register(PlaylistCell.self, forCellWithReuseIdentifier: PlaylistCell.reuseID)

        refreshControl.tintColor = .systemOrange
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: segmented.bottomAnchor, constant: 8),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { [weak self] cv, ip, id in
            guard let self = self else { return nil }
            switch self.currentSection {
            case 0, 1:
                let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
                if let v = self.videos.first(where: { $0.videoID == id }) { cell.configure(with: v) }
                return cell
            case 2:
                let cell = cv.dequeueReusableCell(withReuseIdentifier: PlaylistCell.reuseID, for: ip) as! PlaylistCell
                if let p = self.playlists.first(where: { "pl:" + $0.id == id }) { cell.configure(with: p) }
                return cell
            default:
                let cell = cv.dequeueReusableCell(withReuseIdentifier: ProfileCell.reuseID, for: ip) as! ProfileCell
                if let p = self.subscriptions.first(where: { "sub:" + $0.id == id }) {
                    cell.configure(with: p, kind: p.kind)
                }
                return cell
            }
        }
    }

    private func setupStatusViews() {
        view.addSubview(statusLabel)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textAlignment = .center
        statusLabel.textColor = .secondaryLabel
        statusLabel.font = .preferredFont(forTextStyle: .body)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.numberOfLines = 0
        statusLabel.isHidden = true

        var cfg = UIButton.Configuration.filled()
        cfg.title = "Se connecter"
        cfg.image = UIImage(systemName: "person.crop.circle.badge.checkmark")
        cfg.imagePadding = 8
        cfg.buttonSize = .large
        cfg.cornerStyle = .large
        cfg.baseBackgroundColor = .systemOrange
        cfg.baseForegroundColor = .white
        loginButton.configuration = cfg
        loginButton.translatesAutoresizingMaskIntoConstraints = false
        loginButton.isHidden = true
        loginButton.addTarget(self, action: #selector(onLoginTap), for: .touchUpInside)

        view.addSubview(loginButton)
        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -40),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),

            loginButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 16),
            loginButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loginButton.widthAnchor.constraint(equalToConstant: 240),
            loginButton.heightAnchor.constraint(equalToConstant: 50)
        ])
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] _, env in
            guard let self = self else { return nil }
            let containerWidth = max(320, env.container.effectiveContentSize.width)
            switch self.currentSection {
            case 2:
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                    heightDimension: .fractionalHeight(1)))
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                                 heightDimension: .absolute(80)),
                                                               subitems: [item])
                let s = NSCollectionLayoutSection(group: group)
                s.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 24, trailing: 16)
                s.interGroupSpacing = 10
                return s
            case 3:
                let columns = containerWidth >= 680 ? 5 : 3
                let cardWidth = floor((containerWidth - 20) / CGFloat(columns)) - 10
                let rowHeight = ceil(cardWidth * 0.68 + 68)
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                                                                    heightDimension: .fractionalHeight(1)))
                item.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 5, bottom: 5, trailing: 5)
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                                 heightDimension: .absolute(rowHeight)),
                                                               subitems: Array(repeating: item, count: columns))
                let s = NSCollectionLayoutSection(group: group)
                s.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 10, bottom: 24, trailing: 10)
                return s
            default:
                let columns = containerWidth >= 680 ? 3 : 2
                let cardWidth = floor((containerWidth - 20) / CGFloat(columns)) - 10
                let rowHeight = VideoCell.preferredHeight(forWidth: cardWidth) + 10
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                                                                    heightDimension: .fractionalHeight(1)))
                item.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 5, bottom: 5, trailing: 5)
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                                 heightDimension: .absolute(rowHeight)),
                                                               subitems: Array(repeating: item, count: columns))
                let s = NSCollectionLayoutSection(group: group)
                s.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 10, bottom: 24, trailing: 10)
                return s
            }
        }
    }

    private func updateNavigationItem() {
        let connected = isConnected
        let image = UIImage(systemName: connected ? "person.crop.circle.badge.xmark" : "person.crop.circle.badge.plus")
        let item = UIBarButtonItem(image: image, style: .plain, target: self,
                                   action: connected ? #selector(onLogoutTap) : #selector(onLoginTap))
        item.accessibilityLabel = connected ? "Se déconnecter" : "Se connecter"
        navigationItem.rightBarButtonItem = item
    }

    // MARK: - Data

    private func applySnapshot() {
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0])
        switch currentSection {
        case 0, 1:
            snap.appendItems(videos.map { $0.videoID }, toSection: 0)
        case 2:
            snap.appendItems(playlists.map { "pl:" + $0.id }, toSection: 0)
        default:
            snap.appendItems(subscriptions.map { "sub:" + $0.id }, toSection: 0)
        }
        dataSource.apply(snap, animatingDifferences: false)

        let empty = snap.numberOfItems == 0
        var btnCfg = loginButton.configuration
        btnCfg?.title = "Se connecter"
        loginButton.configuration = btnCfg

        if currentSection == 0 && !isConnected {
            statusLabel.text = empty
                ? "Vos vidéos enregistrées apparaîtront ici.\nConnectez-vous pour retrouver vos favoris du compte."
                : nil
            statusLabel.isHidden = !empty
            loginButton.isHidden = !empty
        } else if !isConnected {
            statusLabel.text = "Connectez-vous pour accéder à cette section."
            statusLabel.isHidden = false
            loginButton.isHidden = false
        } else if empty && !loading {
            statusLabel.text = (currentSection == 3)
                ? "Aucun abonnement trouvé sur votre compte."
                : "Aucun contenu dans cette section."
            statusLabel.isHidden = false
            loginButton.isHidden = true
        } else {
            statusLabel.isHidden = true
            loginButton.isHidden = true
        }
    }

    private func loadSection(reset: Bool) {
        if !reset && loading { return }
        if reset {
            page = 1
            videos = []
            playlists = []
            subscriptions = []
            lastPage = false
            applySnapshot()
        }
        sectionGeneration += 1
        let gen = sectionGeneration
        loading = true

        if currentSection == 0 && !isConnected {
            loading = false
            videos = UserBookmarks.shared.getSavedVideos()
            applySnapshot()
            refreshControl.endRefreshing()
            return
        }

        guard isConnected else {
            loading = false
            applySnapshot()
            refreshControl.endRefreshing()
            return
        }

        let section = currentSection
        let pg = page
        if pg == 1 {
            statusLabel.text = "Chargement…"
            statusLabel.isHidden = false
        }
        loginButton.isHidden = true

        Task { [weak self] in
            guard let self = self else { return }
            let username = await ModernAPIService.shared.ensureUsername()
            do {
                var loadedVideos: [Video] = []
                var loadedPlaylists: [AccountPlaylist] = []
                var loadedSubs: [ProfileResult] = []
                switch section {
                case 0:
                    loadedVideos = try await ModernAPIService.shared.accountVideos(section: .favorites, username: username, page: pg)
                case 1:
                    loadedVideos = try await ModernAPIService.shared.accountVideos(section: .history, username: username, page: pg)
                case 2:
                    loadedPlaylists = try await ModernAPIService.shared.accountPlaylists(username: username, page: pg)
                default:
                    loadedSubs = try await ModernAPIService.shared.accountSubscriptions(username: username, page: pg)
                }
                await MainActor.run {
                    guard gen == self.sectionGeneration, section == self.currentSection else { return }
                    self.loading = false
                    self.refreshControl.endRefreshing()
                    switch section {
                    case 0, 1:
                        let known = Set(self.videos.map { $0.videoID })
                        let unique = loadedVideos.filter { !known.contains($0.videoID) }
                        self.videos.append(contentsOf: unique)
                        self.lastPage = loadedVideos.count < 16 || unique.isEmpty
                    case 2:
                        let known = Set(self.playlists.map { $0.id })
                        let unique = loadedPlaylists.filter { !known.contains($0.id) }
                        self.playlists.append(contentsOf: unique)
                        self.lastPage = loadedPlaylists.count < 16 || unique.isEmpty
                    default:
                        let known = Set(self.subscriptions.map { $0.id })
                        let unique = loadedSubs.filter { !known.contains($0.id) }
                        self.subscriptions.append(contentsOf: unique)
                        // Pornhub mobile subscription sub-tabs return ~11-12 items per page!
                        self.lastPage = loadedSubs.count < 8 || unique.isEmpty
                    }
                    self.applySnapshot()
                }
            } catch {
                await MainActor.run {
                    guard gen == self.sectionGeneration, section == self.currentSection else { return }
                    self.loading = false
                    self.refreshControl.endRefreshing()
                    self.statusLabel.text = error.localizedDescription
                    self.statusLabel.isHidden = false
                    if case ModernAPIError.sessionExpired = error {
                        var cfg = self.loginButton.configuration
                        cfg?.title = "Se reconnecter"
                        self.loginButton.configuration = cfg
                        self.loginButton.isHidden = false
                    } else {
                        self.loginButton.isHidden = true
                    }
                }
            }
        }
    }

    // MARK: - Actions & Notifications

    @objc private func onSegmentChanged() {
        ThemeManager.shared.haptic()
        currentSection = segmented.selectedSegmentIndex
        collectionView.setCollectionViewLayout(makeLayout(), animated: false)
        loadSection(reset: true)
    }

    @objc private func onRefresh() {
        loadSection(reset: true)
    }

    @objc private func onLoginTap() {
        ThemeManager.shared.haptic()
        let login = LoginViewController()
        login.delegate = self
        login.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            login.sheetPresentationController?.detents = [.large()]
            login.sheetPresentationController?.prefersGrabberVisible = true
            login.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(login, animated: true)
    }

    @objc private func onLogoutTap() {
        ThemeManager.shared.haptic()
        let username = AccountSession.shared.accountUsername
        let subtitle = username.isEmpty
            ? "Vos vidéos enregistrées localement seront conservées."
            : "Compte connecté : \(username)\nVos vidéos enregistrées localement seront conservées."
        let alert = UIAlertController(title: "Se déconnecter ?",
                                      message: subtitle,
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Se déconnecter", style: .destructive) { [weak self] _ in
            AccountSession.shared.logout {
                self?.updateNavigationItem()
                self?.loadSection(reset: true)
            }
        })
        present(alert, animated: true)
    }

    @objc private func onSessionChanged() {
        updateNavigationItem()
        loadSection(reset: true)
    }

    @objc private func onFavoritesChanged() {
        if currentSection == 0 {
            if isViewLoaded && view.window != nil {
                loadSection(reset: true)
            } else {
                needsDirtyReload = true
            }
        }
    }

    @objc private func onPlaylistsChanged() {
        if currentSection == 2 {
            if isViewLoaded && view.window != nil {
                loadSection(reset: true)
            } else {
                needsDirtyReload = true
            }
        }
    }

    @objc private func onSubscriptionsChanged() {
        if currentSection == 3 {
            if isViewLoaded && view.window != nil {
                loadSection(reset: true)
            } else {
                needsDirtyReload = true
            }
        }
    }
}

extension AccountTabsViewController: LoginViewControllerDelegate {
    func loginDidSucceed() {
        dismiss(animated: true) { [weak self] in
            guard let self = self else { return }
            self.updateNavigationItem()
            self.loadSection(reset: true)
        }
    }

    func loginDidCancel() {
        dismiss(animated: true)
    }
}

extension AccountTabsViewController: UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        ThemeManager.shared.haptic()
        guard let id = dataSource.itemIdentifier(for: ip) else { return }
        switch currentSection {
        case 0, 1:
            if let v = videos.first(where: { $0.videoID == id }) {
                let d = VideoDetailViewController()
                d.video = v
                d.modalPresentationStyle = .pageSheet
                if #available(iOS 15.0, *) {
                    d.sheetPresentationController?.detents = [.large()]
                    d.sheetPresentationController?.prefersGrabberVisible = true
                    d.sheetPresentationController?.preferredCornerRadius = 24
                }
                present(d, animated: true)
            }
        case 2:
            if let p = playlists.first(where: { "pl:" + $0.id == id }) {
                let detail = PlaylistDetailViewController_V35()
                detail.playlist = p
                detail.modalPresentationStyle = .pageSheet
                if #available(iOS 15.0, *) {
                    detail.sheetPresentationController?.detents = [.large()]
                    detail.sheetPresentationController?.prefersGrabberVisible = true
                    detail.sheetPresentationController?.preferredCornerRadius = 24
                }
                present(detail, animated: true)
            }
        default:
            if let p = subscriptions.first(where: { "sub:" + $0.id == id }) {
                let d = ProfileDetailViewController()
                d.profile = p
                d.kind = p.kind
                d.modalPresentationStyle = .pageSheet
                if #available(iOS 15.0, *) {
                    d.sheetPresentationController?.detents = [.large()]
                    d.sheetPresentationController?.prefersGrabberVisible = true
                    d.sheetPresentationController?.preferredCornerRadius = 24
                }
                present(d, animated: true)
            }
        }
    }

    func collectionView(_ cv: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths {
            guard let id = dataSource.itemIdentifier(for: ip) else { continue }
            switch currentSection {
            case 0, 1:
                if let v = videos.first(where: { $0.videoID == id }),
                   let url = VideoCell.rankedThumbnailURLs(for: v).first {
                    NativeImageLoader.shared.prefetch(with: url)
                }
            case 2:
                if let p = playlists.first(where: { "pl:" + $0.id == id }),
                   let raw = p.thumbURL, let url = URL(string: raw) {
                    NativeImageLoader.shared.prefetch(with: url)
                }
            default:
                if let p = subscriptions.first(where: { "sub:" + $0.id == id }),
                   let raw = p.avatarURL, let url = URL(string: raw) {
                    NativeImageLoader.shared.prefetch(with: url)
                }
            }
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        guard !loading, !lastPage, isConnected else { return }
        guard scrollView.contentSize.height > scrollView.bounds.height else { return }
        let threshold = scrollView.contentSize.height - scrollView.bounds.height - 300
        if scrollView.contentOffset.y > threshold {
            page += 1
            loadSection(reset: false)
        }
    }
}

// MARK: - V35: Widescreen 16:9 Playlist Cell

final class PlaylistCell: UICollectionViewCell {
    static let reuseID = "PlaylistCell"

    private let thumbView = UIImageView()
    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.layer.cornerRadius = 13
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.28).cgColor
        contentView.clipsToBounds = true

        thumbView.translatesAutoresizingMaskIntoConstraints = false
        thumbView.contentMode = .scaleAspectFill
        thumbView.clipsToBounds = true
        thumbView.backgroundColor = .tertiarySystemGroupedBackground
        thumbView.layer.cornerRadius = 8
        thumbView.layer.cornerCurve = .continuous
        thumbView.layer.minificationFilter = .trilinear

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2

        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = .preferredFont(forTextStyle: .caption1)
        countLabel.adjustsFontForContentSizeCategory = true
        countLabel.textColor = .secondaryLabel

        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.tintColor = .tertiaryLabel
        chevron.contentMode = .scaleAspectFit

        contentView.addSubview(thumbView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(countLabel)
        contentView.addSubview(chevron)

        NSLayoutConstraint.activate([
            thumbView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 10),
            thumbView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            thumbView.widthAnchor.constraint(equalToConstant: 104),
            thumbView.heightAnchor.constraint(equalToConstant: 58.5), // True 16:9 widescreen cover

            titleLabel.leadingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: chevron.leadingAnchor, constant: -8),
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 13),

            countLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            countLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),

            chevron.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            chevron.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: 12),
            chevron.heightAnchor.constraint(equalToConstant: 20)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbView.cancelImageLoad()
        thumbView.image = nil
        titleLabel.text = nil
        countLabel.text = nil
    }

    func configure(with playlist: AccountPlaylist) {
        titleLabel.text = playlist.title
        countLabel.text = "\(playlist.videoCount) vidéo\(playlist.videoCount > 1 ? "s" : "")"
        let placeholder = UIImage(systemName: playlist.id.lowercased() == "watchlater" ? "clock.fill" : "play.square.stack.fill")?
            .withTintColor(.systemOrange, renderingMode: .alwaysOriginal)
        if let raw = playlist.thumbURL, !raw.isEmpty, let url = URL(string: raw) {
            thumbView.contentMode = .scaleAspectFill
            thumbView.setImage(with: url, placeholder: placeholder) { [weak self] img in
                self?.thumbView.contentMode = (img == nil) ? .center : .scaleAspectFill
            }
        } else {
            thumbView.cancelImageLoad()
            thumbView.contentMode = .center
            thumbView.image = placeholder
        }
    }
}
