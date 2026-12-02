//
//  V43 (bêta) : taille des cartes adaptée à l'écran (iPhone 4" → iPad 13").
//  HomeViewController_V37.swift
//  unusable_app
//
//  V35: Native HIG-compliant Home — widescreen 16:9 horizontal carousels
//  (`238pt` wide cards with crisp 480x270 native thumbnails), VideoCell_V35
//  scrim & badges, search shortcut, ThemeSelectionViewController_V29 sheet,
//  pull-to-refresh, and one-tap retry on connection error.
//

import UIKit

final class HomeViewController: UIViewController {
    private let refreshControl = UIRefreshControl()
    private var trendingSections: [TrendingSection] = []
    // V41 : rangées locales façon Netflix (fonctionnent hors ligne)
    private var localSections: [TrendingSection] = []
    private var displaySections: [TrendingSection] { localSections + trendingSections }
    private var isLoading = false

    private let headerView: UIView = {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .systemFont(ofSize: 34, weight: .bold)
        l.text = "calcul'ette"
        l.textColor = .label
        l.adjustsFontForContentSizeCategory = true
        return l
    }()

    private let subtitleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .preferredFont(forTextStyle: .subheadline)
        l.adjustsFontForContentSizeCategory = true
        l.text = "Tendances du jour"
        l.textColor = .secondaryLabel
        return l
    }()

    private let searchButton: UIButton = {
        var cfg = UIButton.Configuration.plain()
        cfg.title = "Rechercher vidéos, stars, chaînes…"
        cfg.image = UIImage(systemName: "magnifyingglass")
        cfg.imagePadding = 10
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        cfg.baseForegroundColor = .secondaryLabel
        let b = UIButton(configuration: cfg)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.contentHorizontalAlignment = .leading
        b.backgroundColor = .secondarySystemGroupedBackground
        b.layer.cornerRadius = 12
        b.layer.cornerCurve = .continuous
        return b
    }()

    private let quickLockButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        b.setImage(UIImage(systemName: "lock.fill", withConfiguration: cfg), for: .normal)
        b.tintColor = ThemeManager.shared.accentColor
        b.accessibilityLabel = "Verrouiller maintenant"
        b.isHidden = !AppSettings.shared.hasPasscode
        return b
    }()

    private let themeButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        b.setImage(UIImage(systemName: "circle.lefthalf.filled", withConfiguration: cfg), for: .normal)
        b.tintColor = ThemeManager.shared.accentColor
        b.accessibilityLabel = "Changer de thème"
        return b
    }()

    private let settingsButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        b.setImage(UIImage(systemName: "gearshape.fill", withConfiguration: cfg), for: .normal)
        b.tintColor = ThemeManager.shared.accentColor
        b.accessibilityLabel = "Paramètres"
        return b
    }()

    private let statusLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.numberOfLines = 0
        l.textAlignment = .center
        l.font = .preferredFont(forTextStyle: .body)
        l.adjustsFontForContentSizeCategory = true
        l.textColor = .secondaryLabel
        l.isHidden = true
        return l
    }()

    private let retryButton: UIButton = {
        var cfg = UIButton.Configuration.filled()
        cfg.title = "Réessayer"
        cfg.image = UIImage(systemName: "arrow.clockwise")
        cfg.imagePadding = 6
        cfg.cornerStyle = .capsule
        cfg.baseBackgroundColor = ThemeManager.shared.accentColor
        cfg.baseForegroundColor = .white
        let b = UIButton(configuration: cfg)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.isHidden = true
        return b
    }()

    private var collectionView: UICollectionView!

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        setupHeader()
        setupCollectionView()
        setupStatusViews()
        loadTrending()
        NotificationCenter.default.addObserver(self, selector: #selector(onAccentChanged), name: .didChangeAccentColor, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onLocalDataChanged), name: .didUpdatePlaybackPositions, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onLocalDataChanged), name: .didUpdateWatchHistory, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onOfflineChanged(_:)), name: .didUpdateOfflineDownloads, object: nil)
        // V43.4 : la rangée « Disponibles hors ligne » suit l'état réseau / VPN
        NotificationCenter.default.addObserver(self, selector: #selector(onConnectivityChanged), name: .didChangeNetworkStatus, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onConnectivityChanged), name: .didUpdateVPNStatus, object: nil)
        rebuildLocalSections()
    }

    /// V43.4 : contexte où l'accueil montre les vidéos hors ligne.
    private enum OfflineContext { case none, noNetwork, noVPN }

    private var offlineContext: OfflineContext {
        if NetworkStatus.shared.hasReceivedFirstUpdate && !NetworkStatus.shared.isConnected { return .noNetwork }
        if let vpn = VPNGuard.shared.lastStatus, !vpn.isActive { return .noVPN }
        return .none
    }

    private var lastOfflineContext: OfflineContext = .none

    @objc private func onConnectivityChanged() {
        guard offlineContext != lastOfflineContext else { return }
        onLocalDataChanged()
    }

    private func updateSubtitle() {
        switch offlineContext {
        case .none: subtitleLabel.text = "Tendances du jour"
        case .noNetwork: subtitleLabel.text = "Hors ligne · vos vidéos téléchargées"
        case .noVPN: subtitleLabel.text = "VPN déconnecté · vidéos hors ligne disponibles"
        }
    }

    private func rebuildLocalSections() {
        var secs: [TrendingSection] = []
        let history = UserBookmarks.shared.getWatchedVideos()
        let byID = Dictionary(history.map { ($0.videoID, $0) }, uniquingKeysWith: { a, _ in a })
        let offline = OfflineDownloadManager.shared.completedEntries
        let offlineByID = Dictionary(offline.map { ($0.id, $0.video) }, uniquingKeysWith: { a, _ in a })
        let continueVideos = PlaybackPositionStore.shared.inProgressIDs()
            .compactMap { byID[$0] ?? offlineByID[$0] }
            .prefix(20)
        if !continueVideos.isEmpty {
            secs.append(TrendingSection(title: "Continuer à regarder", videos: Array(continueVideos), kind: .recentlyFeatured))
        }
        // V43.4 : vidéos hors ligne sur l'accueil UNIQUEMENT sans connexion ou sans VPN (en premier).
        let context = offlineContext
        lastOfflineContext = context
        if context != .none {
            let downloaded = offline.filter { OfflineDownloadManager.shared.isDownloaded($0.id) }.map { $0.video }
            if !downloaded.isEmpty {
                let title = context == .noNetwork ? "Disponibles hors ligne" : "Disponibles hors ligne · sans VPN"
                secs.insert(TrendingSection(title: title, videos: downloaded, kind: .recentlyFeatured), at: 0)
            }
        }
        localSections = secs
        updateSubtitle()
    }

    private var localReloadPending = false
    @objc private func onLocalDataChanged() {
        guard !localReloadPending else { return }
        localReloadPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self = self else { return }
            self.localReloadPending = false
            self.rebuildLocalSections()
            self.collectionView?.reloadData()
            if !self.displaySections.isEmpty { self.statusLabel.isHidden = true; self.retryButton.isHidden = true }
        }
    }

    @objc private func onOfflineChanged(_ note: Notification) {
        // On ignore les simples mises à jour de progression
        if let id = note.object as? String, let e = OfflineDownloadManager.shared.entry(for: id), e.isActive { return }
        onLocalDataChanged()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func onAccentChanged() {
        let accent = ThemeManager.shared.accentColor
        themeButton.tintColor = accent
        settingsButton.tintColor = accent
        quickLockButton.tintColor = accent
        refreshControl.tintColor = accent
        var rCfg = retryButton.configuration
        rCfg?.baseBackgroundColor = accent
        retryButton.configuration = rCfg
        collectionView?.reloadData()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        quickLockButton.isHidden = !AppSettings.shared.hasPasscode
        rebuildLocalSections()
        collectionView?.reloadData()
        if trendingSections.isEmpty && !isLoading { loadTrending() }
    }

    private func setupHeader() {
        view.addSubview(headerView)
        headerView.addSubview(titleLabel)
        headerView.addSubview(subtitleLabel)
        headerView.addSubview(searchButton)
        headerView.addSubview(quickLockButton)
        headerView.addSubview(themeButton)
        headerView.addSubview(settingsButton)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 20),
            titleLabel.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: quickLockButton.leadingAnchor, constant: -6),

            quickLockButton.trailingAnchor.constraint(equalTo: themeButton.leadingAnchor, constant: -2),
            quickLockButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            quickLockButton.widthAnchor.constraint(equalToConstant: 40),
            quickLockButton.heightAnchor.constraint(equalToConstant: 40),

            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            themeButton.trailingAnchor.constraint(equalTo: settingsButton.leadingAnchor, constant: -2),
            themeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            themeButton.widthAnchor.constraint(equalToConstant: 40),
            themeButton.heightAnchor.constraint(equalToConstant: 40),

            settingsButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -14),
            settingsButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            settingsButton.widthAnchor.constraint(equalToConstant: 40),
            settingsButton.heightAnchor.constraint(equalToConstant: 40),

            searchButton.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 12),
            searchButton.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 20),
            searchButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -20),
            searchButton.heightAnchor.constraint(equalToConstant: 46),
            searchButton.bottomAnchor.constraint(equalTo: headerView.bottomAnchor, constant: -8)
        ])

        searchButton.addTarget(self, action: #selector(onSearchTap), for: .touchUpInside)
        themeButton.addTarget(self, action: #selector(onThemeTap), for: .touchUpInside)
        settingsButton.addTarget(self, action: #selector(onSettingsTap), for: .touchUpInside)
        quickLockButton.addTarget(self, action: #selector(onQuickLockTap), for: .touchUpInside)
    }

    private func setupCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] _, env in
            self?.makeSectionLayout(containerWidth: env.container.effectiveContentSize.width)
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.delegate = self
        collectionView.dataSource = self
        collectionView.prefetchDataSource = self
        collectionView.backgroundColor = .clear
        collectionView.showsVerticalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.register(SectionHeaderView.self,
                                forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                                withReuseIdentifier: SectionHeaderView.reuseID)
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)

        refreshControl.tintColor = ThemeManager.shared.accentColor
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }

    private func setupStatusViews() {
        view.addSubview(statusLabel)
        view.addSubview(retryButton)
        retryButton.addTarget(self, action: #selector(onRefresh), for: .touchUpInside)

        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor, constant: -18),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),

            retryButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 14),
            retryButton.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor)
        ])
    }

    /// V43 : cartes adaptées à l'écran (iPhone 4" → iPad 13").
    private func makeSectionLayout(containerWidth: CGFloat) -> NSCollectionLayoutSection {
        let groupWidth: CGFloat
        switch containerWidth {
        case ..<350: groupWidth = 216      // iPhone SE 1re gén. / 4"
        case ..<700: groupWidth = 238      // iPhone
        case ..<1000: groupWidth = 286     // iPad portrait / Split View
        default: groupWidth = 320          // iPad paysage, 12,9"–13"
        }
        let cardWidth: CGFloat = groupWidth - 12
        let groupHeight = VideoCell.preferredHeight(forWidth: cardWidth)

        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                            heightDimension: .fractionalHeight(1)))
        item.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6)

        let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .absolute(groupWidth),
                                                                         heightDimension: .absolute(groupHeight)),
                                                       subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
        section.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 22, trailing: 14)
        section.interGroupSpacing = 4

        let header = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(38)),
            elementKind: UICollectionView.elementKindSectionHeader,
            alignment: .topLeading)
        section.boundarySupplementaryItems = [header]
        return section
    }

    @objc private func onQuickLockTap() {
        ThemeManager.shared.haptic(.medium)
        AppLockManager.shared.lockImmediately(startInCalculator: false)
    }

    func scrollToTopIfPossible() {
        guard isViewLoaded, collectionView.contentOffset.y > 0 else { return }
        collectionView.setContentOffset(.zero, animated: true)
    }

    @objc private func onSearchTap() {
        ThemeManager.shared.haptic()
        if let vcs = tabBarController?.viewControllers,
           let idx = vcs.firstIndex(where: { ($0 as? UINavigationController)?.viewControllers.first is SearchViewController }) {
            tabBarController?.selectedIndex = idx
        } else {
            tabBarController?.selectedIndex = 3
        }
    }

    @objc private func onSettingsTap() {
        ThemeManager.shared.haptic()
        let settings = SettingsViewController_V37()
        let nav = UINavigationController(rootViewController: settings)
        nav.navigationBar.prefersLargeTitles = true
        settings.navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(onDismissPresentedSettings)
        )
        nav.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            nav.sheetPresentationController?.detents = [.large()]
            nav.sheetPresentationController?.prefersGrabberVisible = true
            nav.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(nav, animated: true)
    }

    @objc private func onDismissPresentedSettings() {
        presentedViewController?.dismiss(animated: true)
    }

    @objc private func onThemeTap() {
        ThemeManager.shared.haptic()
        let sheet = ThemeSelectionViewController_V29()
        sheet.onSelect = { [weak self] _ in
            self?.updateColors()
        }
        sheet.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            sheet.sheetPresentationController?.detents = [.medium()]
            sheet.sheetPresentationController?.prefersGrabberVisible = true
            sheet.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(sheet, animated: true)
    }

    @objc private func onRefresh() { loadTrending() }

    private func updateColors() {
        view.backgroundColor = .systemGroupedBackground
        titleLabel.textColor = .label
        subtitleLabel.textColor = .secondaryLabel
        searchButton.backgroundColor = .secondarySystemGroupedBackground
        collectionView.reloadData()
    }

    private func loadTrending() {
        guard !isLoading else { return }
        isLoading = true
        retryButton.isHidden = true
        if trendingSections.isEmpty && localSections.isEmpty {
            statusLabel.isHidden = false
            statusLabel.text = "Chargement des tendances…"
        }

        Task { [weak self] in
            guard let self = self else { return }
            do {
                let sections = try await ModernAPIService.shared.trendingSections()
                await MainActor.run {
                    self.trendingSections = sections
                    self.isLoading = false
                    self.refreshControl.endRefreshing()
                    self.statusLabel.isHidden = !sections.isEmpty || !self.localSections.isEmpty
                    self.statusLabel.text = sections.isEmpty ? "Aucune tendance disponible pour le moment." : nil
                    self.retryButton.isHidden = !sections.isEmpty
                    self.collectionView.reloadData()
                }
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.refreshControl.endRefreshing()
                    if self.trendingSections.isEmpty && !self.localSections.isEmpty {
                        // Hors ligne : les rangées locales restent affichées
                        self.statusLabel.isHidden = true
                        self.retryButton.isHidden = true
                        self.collectionView.reloadData()
                    } else if self.trendingSections.isEmpty {
                        self.statusLabel.text = error.localizedDescription
                        self.statusLabel.isHidden = false
                        self.retryButton.isHidden = false
                    }
                }
            }
        }
    }
}

extension HomeViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func numberOfSections(in cv: UICollectionView) -> Int { displaySections.count }

    func collectionView(_ cv: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        displaySections[section].videos.count
    }

    func collectionView(_ cv: UICollectionView, viewForSupplementaryElementOfKind kind: String, at ip: IndexPath) -> UICollectionReusableView {
        guard kind == UICollectionView.elementKindSectionHeader else { return UICollectionReusableView() }
        let header = cv.dequeueReusableSupplementaryView(ofKind: kind,
                                                         withReuseIdentifier: SectionHeaderView.reuseID,
                                                         for: ip) as! SectionHeaderView
        header.configure(displaySections[ip.section].title)
        return header
    }

    func collectionView(_ cv: UICollectionView, cellForItemAt ip: IndexPath) -> UICollectionViewCell {
        let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
        cell.configure(with: displaySections[ip.section].videos[ip.item])
        return cell
    }

    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        ThemeManager.shared.haptic()
        let video = displaySections[ip.section].videos[ip.item]
        presentVideo(video)
    }
}

extension HomeViewController: UICollectionViewDataSourcePrefetching {
    func collectionView(_ cv: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths where ip.section < displaySections.count && ip.item < displaySections[ip.section].videos.count {
            let video = displaySections[ip.section].videos[ip.item]
            if let url = VideoCell.rankedThumbnailURLs(for: video).first {
                NativeImageLoader.shared.prefetch(with: url)
            }
        }
    }
}

extension HomeViewController {
    private func presentVideo(_ video: Video) {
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

final class SectionHeaderView: UICollectionReusableView {
    static let reuseID = "SectionHeader"
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 20, weight: .bold)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ title: String) { label.text = title }
}
