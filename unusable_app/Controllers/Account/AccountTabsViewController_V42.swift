//
//  AccountTabsViewController_V42.swift
//  unusable_app
//
//  V41 (bêta) : carte « Vidéos hors ligne » toujours visible en haut de l'onglet Compte
//  (fonctionne sans connexion internet et sans compte) avec résumé en direct
//  (nombre, taille, téléchargements en cours en %).
//
//  V36: Native account hub (`Favoris` | `Historique` | `Playlists` | `Abonnements`):
//    - Fixes the `Historique` scroll overlay bug: `statusLabel` and `loginButton`
//      NEVER appear on top of already-loaded videos/items when scrolling to a later
//      page (`pg > 1` or non-empty list), and `lastPage = true` stops pagination cleanly.
//    - Dynamic accent color support via `ThemeManager.shared.accentColor`.
//

import UIKit

final class AccountTabsViewController: UIViewController {
    var presetSectionIndex: Int? = 0
    var screenTitle: String?

    private let segmented = UISegmentedControl(items: ["Favoris", "Historique", "Playlists", "Abonnements"])
    private let offlineCard = UIControl()
    private let offlineIcon = UIImageView()
    private let offlineTitle = UILabel()
    private let offlineSubtitle = UILabel()
    private let offlineChevron = UIImageView()
    // V42 : tuile « Mes enregistrements » (vidéos filmées pendant la lecture)
    private let recordingsTile = UIControl()
    private let recordingsCount = UILabel()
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

    private var currentSectionHasItems: Bool {
        switch currentSection {
        case 0, 1: return !videos.isEmpty
        case 2: return !playlists.isEmpty
        default: return !subscriptions.isEmpty
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        title = screenTitle ?? "Mon compte"
        navigationItem.largeTitleDisplayMode = .never
        setupOfflineCard()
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
        updateOfflineCard()
        refreshControl.tintColor = ThemeManager.shared.accentColor
        updateLoginButtonAccent()
        updateNavigationItem()
        if needsDirtyReload {
            needsDirtyReload = false
            loadSection(reset: true)
        } else if (currentSection == 0 || currentSection == 1) && !isConnected {
            loadSection(reset: true)
        }
    }

    private func registerNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(onSessionChanged), name: .didUpdateAccountSession, object: nil)
        nc.addObserver(self, selector: #selector(onFavoritesChanged), name: .didUpdateAccountFavorites, object: nil)
        nc.addObserver(self, selector: #selector(onHistoryChanged), name: .didUpdateWatchHistory, object: nil)
        nc.addObserver(self, selector: #selector(onPlaylistsChanged), name: .didUpdateAccountPlaylists, object: nil)
        nc.addObserver(self, selector: #selector(onSubscriptionsChanged), name: .didUpdateAccountSubscriptions, object: nil)
        nc.addObserver(self, selector: #selector(onSettingsChanged), name: .didUpdateAppSettings, object: nil)
        nc.addObserver(self, selector: #selector(updateOfflineCard), name: .didUpdateOfflineDownloads, object: nil)
        nc.addObserver(self, selector: #selector(onPositionsChanged), name: .didUpdatePlaybackPositions, object: nil)
    }

    // MARK: - V41 Vidéos hors ligne

    private func setupOfflineCard() {
        offlineCard.translatesAutoresizingMaskIntoConstraints = false
        offlineCard.backgroundColor = .secondarySystemGroupedBackground
        offlineCard.layer.cornerRadius = 14
        offlineCard.layer.cornerCurve = .continuous
        offlineCard.accessibilityLabel = "Vidéos hors ligne"
        offlineCard.accessibilityTraits = .button
        offlineCard.addTarget(self, action: #selector(onOfflineCardTap), for: .touchUpInside)
        offlineCard.addTarget(self, action: #selector(onOfflineCardDown), for: [.touchDown, .touchDragEnter])
        offlineCard.addTarget(self, action: #selector(onOfflineCardUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])

        let iconBg = UIView()
        iconBg.translatesAutoresizingMaskIntoConstraints = false
        iconBg.backgroundColor = ThemeManager.shared.accentColor
        iconBg.layer.cornerRadius = 10
        iconBg.layer.cornerCurve = .continuous
        iconBg.isUserInteractionEnabled = false
        iconBg.tag = 4101
        offlineIcon.image = UIImage(systemName: "arrow.down.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .bold))
        offlineIcon.tintColor = .white
        offlineIcon.translatesAutoresizingMaskIntoConstraints = false
        iconBg.addSubview(offlineIcon)

        offlineTitle.text = "Vidéos hors ligne"
        offlineTitle.font = .systemFont(ofSize: 16, weight: .semibold)
        offlineTitle.textColor = .label
        offlineSubtitle.font = .systemFont(ofSize: 12)
        offlineSubtitle.textColor = .secondaryLabel
        offlineSubtitle.numberOfLines = 1

        let texts = UIStackView(arrangedSubviews: [offlineTitle, offlineSubtitle])
        texts.axis = .vertical
        texts.spacing = 2
        texts.isUserInteractionEnabled = false
        texts.translatesAutoresizingMaskIntoConstraints = false

        offlineChevron.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        offlineChevron.tintColor = .tertiaryLabel
        offlineChevron.translatesAutoresizingMaskIntoConstraints = false

        offlineCard.addSubview(iconBg)
        offlineCard.addSubview(texts)
        offlineCard.addSubview(offlineChevron)
        view.addSubview(offlineCard)
        setupRecordingsTile()

        NSLayoutConstraint.activate([
            offlineCard.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            offlineCard.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            offlineCard.trailingAnchor.constraint(equalTo: recordingsTile.leadingAnchor, constant: -10),
            offlineCard.heightAnchor.constraint(equalToConstant: 58),

            iconBg.leadingAnchor.constraint(equalTo: offlineCard.leadingAnchor, constant: 12),
            iconBg.centerYAnchor.constraint(equalTo: offlineCard.centerYAnchor),
            iconBg.widthAnchor.constraint(equalToConstant: 36),
            iconBg.heightAnchor.constraint(equalToConstant: 36),
            offlineIcon.centerXAnchor.constraint(equalTo: iconBg.centerXAnchor),
            offlineIcon.centerYAnchor.constraint(equalTo: iconBg.centerYAnchor),

            texts.leadingAnchor.constraint(equalTo: iconBg.trailingAnchor, constant: 12),
            texts.centerYAnchor.constraint(equalTo: offlineCard.centerYAnchor),
            texts.trailingAnchor.constraint(lessThanOrEqualTo: offlineChevron.leadingAnchor, constant: -8),

            offlineChevron.trailingAnchor.constraint(equalTo: offlineCard.trailingAnchor, constant: -14),
            offlineChevron.centerYAnchor.constraint(equalTo: offlineCard.centerYAnchor)
        ])
        updateOfflineCard()
    }

    @objc private func updateOfflineCard() {
        offlineSubtitle.text = OfflineDownloadManager.shared.summaryText
        offlineCard.viewWithTag(4101)?.backgroundColor = ThemeManager.shared.accentColor
    }

    @objc private func onOfflineCardDown() {
        UIView.animate(withDuration: 0.12) { self.offlineCard.alpha = 0.6 }
    }

    @objc private func onOfflineCardUp() {
        UIView.animate(withDuration: 0.18) { self.offlineCard.alpha = 1 }
    }

    @objc private func onOfflineCardTap() {
        ThemeManager.shared.haptic()
        openOfflineVideos(animated: true)
    }

    private func setupRecordingsTile() {
        recordingsTile.translatesAutoresizingMaskIntoConstraints = false
        recordingsTile.backgroundColor = .secondarySystemGroupedBackground
        recordingsTile.layer.cornerRadius = 14
        recordingsTile.layer.cornerCurve = .continuous
        recordingsTile.accessibilityLabel = "Mes enregistrements"
        recordingsTile.accessibilityTraits = .button
        recordingsTile.addTarget(self, action: #selector(onRecordingsTap), for: .touchUpInside)
        recordingsTile.addTarget(self, action: #selector(onRecordingsDown), for: [.touchDown, .touchDragEnter])
        recordingsTile.addTarget(self, action: #selector(onRecordingsUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])

        let icon = UIImageView(image: UIImage(systemName: "video.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .bold)))
        icon.tintColor = .systemRed
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.isUserInteractionEnabled = false
        recordingsCount.font = .systemFont(ofSize: 11, weight: .semibold)
        recordingsCount.textColor = .secondaryLabel
        recordingsCount.textAlignment = .center
        recordingsCount.translatesAutoresizingMaskIntoConstraints = false
        recordingsTile.addSubview(icon)
        recordingsTile.addSubview(recordingsCount)
        view.addSubview(recordingsTile)
        NSLayoutConstraint.activate([
            recordingsTile.topAnchor.constraint(equalTo: offlineCard.topAnchor),
            recordingsTile.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            recordingsTile.widthAnchor.constraint(equalToConstant: 64),
            recordingsTile.heightAnchor.constraint(equalToConstant: 58),
            icon.centerXAnchor.constraint(equalTo: recordingsTile.centerXAnchor),
            icon.topAnchor.constraint(equalTo: recordingsTile.topAnchor, constant: 11),
            recordingsCount.centerXAnchor.constraint(equalTo: recordingsTile.centerXAnchor),
            recordingsCount.bottomAnchor.constraint(equalTo: recordingsTile.bottomAnchor, constant: -8),
            recordingsCount.widthAnchor.constraint(lessThanOrEqualTo: recordingsTile.widthAnchor, constant: -6)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(updateRecordingsTile), name: .didUpdateCameraRecordings, object: nil)
        updateRecordingsTile()
    }

    @objc private func updateRecordingsTile() {
        let n = CameraRecordingStore.shared.recordings.count
        recordingsCount.text = n == 0 ? "Vidéos" : "\(n) vidéo\(n > 1 ? "s" : "")"
        recordingsTile.accessibilityValue = CameraRecordingStore.shared.summaryText
    }

    @objc private func onRecordingsDown() {
        UIView.animate(withDuration: 0.12) { self.recordingsTile.alpha = 0.6 }
    }

    @objc private func onRecordingsUp() {
        UIView.animate(withDuration: 0.18) { self.recordingsTile.alpha = 1 }
    }

    @objc private func onRecordingsTap() {
        ThemeManager.shared.haptic()
        if navigationController?.topViewController is CameraRecordingsViewController { return }
        navigationController?.pushViewController(CameraRecordingsViewController(), animated: true)
    }

    func openOfflineVideos(animated: Bool) {
        if navigationController?.topViewController is OfflineVideosViewController { return }
        navigationController?.popToRootViewController(animated: false)
        navigationController?.pushViewController(OfflineVideosViewController(), animated: animated)
    }

    @objc private func onPositionsChanged() {
        guard (currentSection == 0 || currentSection == 1), let ds = dataSource else { return }
        var snap = ds.snapshot()
        guard snap.numberOfItems > 0 else { return }
        snap.reloadItems(snap.itemIdentifiers)
        ds.apply(snap, animatingDifferences: false)
    }

    // MARK: - Setup

    private func setupSegmented() {
        segmented.translatesAutoresizingMaskIntoConstraints = false
        segmented.selectedSegmentIndex = 0
        segmented.addTarget(self, action: #selector(onSegmentChanged), for: .valueChanged)
        view.addSubview(segmented)
        NSLayoutConstraint.activate([
            segmented.topAnchor.constraint(equalTo: offlineCard.bottomAnchor, constant: 10),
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

        refreshControl.tintColor = ThemeManager.shared.accentColor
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
        cfg.baseBackgroundColor = ThemeManager.shared.accentColor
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

    private func updateLoginButtonAccent() {
        var cfg = loginButton.configuration
        cfg?.baseBackgroundColor = ThemeManager.shared.accentColor
        loginButton.configuration = cfg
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
        let authItem = UIBarButtonItem(image: image, style: .plain, target: self,
                                       action: connected ? #selector(onLogoutTap) : #selector(onLoginTap))
        authItem.accessibilityLabel = connected ? "Se déconnecter" : "Se connecter"

        let gearItem = UIBarButtonItem(
            image: UIImage(systemName: "gearshape"),
            style: .plain,
            target: self,
            action: #selector(onSettingsGearTap)
        )
        gearItem.accessibilityLabel = "Paramètres"
        navigationItem.rightBarButtonItems = [gearItem, authItem]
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
        btnCfg?.baseBackgroundColor = ThemeManager.shared.accentColor
        loginButton.configuration = btnCfg

        // V36 guarantee: NEVER show statusLabel or loginButton on top of non-empty content!
        guard empty else {
            statusLabel.isHidden = true
            loginButton.isHidden = true
            return
        }

        if currentSection == 0 && !isConnected {
            statusLabel.text = "Vos vidéos enregistrées apparaîtront ici.\nConnectez-vous pour retrouver vos favoris du compte."
            statusLabel.isHidden = false
            loginButton.isHidden = false
        } else if currentSection == 1 && !isConnected {
            statusLabel.text = "Aucune vidéo lancée récemment.\nUne vidéo n'est ajoutée à l'historique que lorsque vous lancez sa lecture."
            statusLabel.isHidden = false
            loginButton.isHidden = true
        } else if !isConnected {
            statusLabel.text = "Connectez-vous pour accéder à cette section."
            statusLabel.isHidden = false
            loginButton.isHidden = false
        } else if !loading {
            statusLabel.text = (currentSection == 3)
                ? "Aucun abonnement trouvé sur votre compte."
                : "Aucun contenu dans cette section."
            statusLabel.isHidden = false
            loginButton.isHidden = true
        } else {
            statusLabel.isHidden = false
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
            lastPage = true
            applySnapshot()
            refreshControl.endRefreshing()
            return
        }

        if currentSection == 1 && !isConnected {
            loading = false
            videos = UserBookmarks.shared.getWatchedVideos()
            lastPage = true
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
        if pg == 1 && !currentSectionHasItems {
            statusLabel.text = "Chargement…"
            statusLabel.isHidden = false
        } else {
            statusLabel.isHidden = true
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
                        self.lastPage = loadedSubs.count < 8 || unique.isEmpty
                    }
                    self.applySnapshot()
                }
            } catch {
                await MainActor.run {
                    guard gen == self.sectionGeneration, section == self.currentSection else { return }
                    self.loading = false
                    self.refreshControl.endRefreshing()

                    // V36 FIX: When scrolling (`pg > 1`) or when videos/items are ALREADY loaded on screen,
                    // treat any error as end-of-pagination and NEVER float an error/session label over the grid!
                    if pg > 1 || self.currentSectionHasItems {
                        self.lastPage = true
                        self.statusLabel.isHidden = true
                        self.loginButton.isHidden = true
                        return
                    }

                    self.statusLabel.text = error.localizedDescription
                    self.statusLabel.isHidden = false
                    if case ModernAPIError.sessionExpired = error {
                        var cfg = self.loginButton.configuration
                        cfg?.title = "Se reconnecter"
                        cfg?.baseBackgroundColor = ThemeManager.shared.accentColor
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

    @objc private func onSettingsChanged() {
        refreshControl.tintColor = ThemeManager.shared.accentColor
        updateLoginButtonAccent()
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

    @objc private func onHistoryChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if self.currentSection == 1 {
                if self.isViewLoaded && self.view.window != nil {
                    self.loadSection(reset: true)
                } else {
                    self.needsDirtyReload = true
                }
            }
        }
    }

    @objc private func onSettingsGearTap() {
        ThemeManager.shared.haptic()
        let settings = SettingsViewController_V37()
        navigationController?.pushViewController(settings, animated: true)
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
                openSubscriptionProfile(p)
            }
        }
    }

    private func openSubscriptionProfile(_ p: ProfileResult) {
        let d = ProfileDetailViewController()
        d.profile = p
        d.kind = p.kind
        d.initialSubscribedState = true
        d.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            d.sheetPresentationController?.detents = [.large()]
            d.sheetPresentationController?.prefersGrabberVisible = true
            d.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(d, animated: true)
    }

    func collectionView(_ cv: UICollectionView,
                        contextMenuConfigurationForItemAt indexPath: IndexPath,
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return nil }
        switch currentSection {
        case 0, 1:
            guard let v = videos.first(where: { $0.videoID == id }) else { return nil }
            let isFavTab = (currentSection == 0)
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                var actions: [UIAction] = []
                actions.append(UIAction(title: "Ouvrir la vidéo", image: UIImage(systemName: "play.rectangle")) { [weak self] _ in
                    guard let self = self else { return }
                    let d = VideoDetailViewController()
                    d.video = v
                    d.modalPresentationStyle = .pageSheet
                    if #available(iOS 15.0, *) {
                        d.sheetPresentationController?.detents = [.large()]
                        d.sheetPresentationController?.prefersGrabberVisible = true
                        d.sheetPresentationController?.preferredCornerRadius = 24
                    }
                    self.present(d, animated: true)
                })
                actions.append(UIAction(title: "Partager", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                    guard let self = self,
                          let url = URL(string: v.url ?? AccountSession.shared.videoURL(for: v.videoID)) else { return }
                    let ac = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    ac.popoverPresentationController?.sourceView = self.view
                    self.present(ac, animated: true)
                })
                if isFavTab {
                    actions.append(UIAction(title: "Retirer des favoris", image: UIImage(systemName: "heart.slash"), attributes: .destructive) { [weak self] _ in
                        self?.removeFavoriteVideoFromMenu(v)
                    })
                }
                return UIMenu(title: v.title ?? "", children: actions)
            }
        case 3:
            guard let p = subscriptions.first(where: { "sub:" + $0.id == id }) else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                let openAction = UIAction(title: "Voir le profil", image: UIImage(systemName: "person.crop.circle")) { [weak self] _ in
                    self?.openSubscriptionProfile(p)
                }
                let unsubAction = UIAction(
                    title: "Se désabonner",
                    image: UIImage(systemName: "bell.slash.fill"),
                    attributes: .destructive
                ) { [weak self] _ in
                    self?.unsubscribeDirectlyFromGrid(p)
                }
                return UIMenu(title: p.name, children: [openAction, unsubAction])
            }
        default:
            return nil
        }
    }

    private func unsubscribeDirectlyFromGrid(_ p: ProfileResult) {
        Task { [weak self] in
            let res = await ModernAPIService.shared.toggleSubscription(
                profile: p,
                kind: p.kind,
                currentlySubscribed: true
            )
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                if res.ok && !res.isSubscribed {
                    ThemeManager.shared.haptic(.medium)
                    let targetSlug = AccountSession.profileSlug(for: p)
                    self.subscriptions.removeAll {
                        $0.id == p.id || (!targetSlug.isEmpty && AccountSession.profileSlug(for: $0) == targetSlug)
                    }
                    self.applySnapshot()
                }
                self.showAccountToast(res.message)
            }
        }
    }

    private func removeFavoriteVideoFromMenu(_ v: Video) {
        if isConnected {
            Task { [weak self] in
                let res = await ModernAPIService.shared.toggleFavorite(viewKey: v.videoID)
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    if res.ok && !res.added {
                        UserBookmarks.shared.removeVideoBookmark(video: v)
                        self.videos.removeAll { $0.videoID == v.videoID }
                        self.applySnapshot()
                    }
                    self.showAccountToast(res.message)
                }
            }
        } else {
            UserBookmarks.shared.removeVideoBookmark(video: v)
            videos.removeAll { $0.videoID == v.videoID }
            applySnapshot()
            showAccountToast("Retiré des vidéos enregistrées")
        }
    }

    private func showAccountToast(_ msg: String) {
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

    func scrollToTopIfPossible() {
        guard isViewLoaded, collectionView.contentOffset.y > -collectionView.adjustedContentInset.top else { return }
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: true)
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

// MARK: - V36: Widescreen 16:9 Playlist Cell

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
            thumbView.heightAnchor.constraint(equalToConstant: 58.5),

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
            .withTintColor(ThemeManager.shared.accentColor, renderingMode: .alwaysOriginal)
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
