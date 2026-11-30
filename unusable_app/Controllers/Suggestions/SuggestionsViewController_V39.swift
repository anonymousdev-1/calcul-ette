//
//  SuggestionsViewController_V39.swift
//  unusable_app
//
//  V39: Onglet "Suggestions" — exposition verticale infinie de grandes miniatures 16:9
//  empilées l'une au-dessus de l'autre (comme les cartes de l'écran d'accueil, mais en
//  pleine largeur et en scroll vertical infini sans fin).
//

import UIKit

final class SuggestionsViewController: UIViewController {
    private let headerView = UIView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let quickLockButton = UIButton(type: .system)
    private let modesScrollView = UIScrollView()
    private let modesStack = UIStackView()

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private let refreshControl = UIRefreshControl()
    private let statusLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private let bottomSpinner = UIActivityIndicatorView(style: .medium)

    private var selectedMode: ModernAPIService.RecommendationFeedMode = .forYou
    private var videos: [Video] = []
    private var seenIDs = Set<String>()
    private var page = 1
    private var isLoading = false
    private var loadGeneration = 0
    private var consecutiveEmptyHops = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        setupHeader()
        setupCollectionView()
        setupStatusViews()
        rebuildModePills()
        loadNextPage(reset: true)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onSettingsChanged),
            name: .didUpdateAppSettings,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onAccentChanged),
            name: .didChangeAccentColor,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        quickLockButton.isHidden = !AppSettings.shared.hasPasscode
        if videos.isEmpty && !isLoading {
            loadNextPage(reset: true)
        }
    }

    // MARK: - Header & Mode Pills

    private func setupHeader() {
        let accent = ThemeManager.shared.accentColor
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.backgroundColor = .systemGroupedBackground
        view.addSubview(headerView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 30, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.text = "Suggestions"

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = .preferredFont(forTextStyle: .footnote)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.text = "Miniatures recommandées · défilement infini"

        let lockCfg = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        quickLockButton.translatesAutoresizingMaskIntoConstraints = false
        quickLockButton.setImage(UIImage(systemName: "lock.fill", withConfiguration: lockCfg), for: .normal)
        quickLockButton.tintColor = accent
        quickLockButton.accessibilityLabel = "Verrouiller maintenant"
        quickLockButton.isHidden = !AppSettings.shared.hasPasscode
        quickLockButton.addTarget(self, action: #selector(onQuickLockTap), for: .touchUpInside)

        modesScrollView.translatesAutoresizingMaskIntoConstraints = false
        modesScrollView.showsHorizontalScrollIndicator = false
        modesStack.translatesAutoresizingMaskIntoConstraints = false
        modesStack.axis = .horizontal
        modesStack.spacing = 8
        modesStack.alignment = .center
        modesScrollView.addSubview(modesStack)

        headerView.addSubview(titleLabel)
        headerView.addSubview(subtitleLabel)
        headerView.addSubview(quickLockButton)
        headerView.addSubview(modesScrollView)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            titleLabel.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 18),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: quickLockButton.leadingAnchor, constant: -8),

            quickLockButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            quickLockButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -16),
            quickLockButton.widthAnchor.constraint(equalToConstant: 40),
            quickLockButton.heightAnchor.constraint(equalToConstant: 40),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -18),

            modesScrollView.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 10),
            modesScrollView.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            modesScrollView.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            modesScrollView.bottomAnchor.constraint(equalTo: headerView.bottomAnchor, constant: -8),

            modesStack.topAnchor.constraint(equalTo: modesScrollView.contentLayoutGuide.topAnchor),
            modesStack.bottomAnchor.constraint(equalTo: modesScrollView.contentLayoutGuide.bottomAnchor),
            modesStack.leadingAnchor.constraint(equalTo: modesScrollView.contentLayoutGuide.leadingAnchor, constant: 18),
            modesStack.trailingAnchor.constraint(equalTo: modesScrollView.contentLayoutGuide.trailingAnchor, constant: -18),
            modesScrollView.heightAnchor.constraint(equalTo: modesStack.heightAnchor)
        ])
    }

    private func rebuildModePills() {
        let accent = ThemeManager.shared.accentColor
        modesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        for mode in ModernAPIService.RecommendationFeedMode.allCases {
            let isSelected = (mode == selectedMode)
            var cfg = isSelected ? UIButton.Configuration.filled() : UIButton.Configuration.tinted()
            cfg.title = mode.title
            cfg.image = UIImage(systemName: mode.iconName)
            cfg.imagePadding = 5
            cfg.buttonSize = .small
            cfg.cornerStyle = .capsule
            if isSelected {
                cfg.baseBackgroundColor = accent
                cfg.baseForegroundColor = .white
            } else {
                cfg.baseBackgroundColor = .secondarySystemFill
                cfg.baseForegroundColor = .label
            }
            let btn = UIButton(configuration: cfg, primaryAction: UIAction { [weak self] _ in
                self?.selectMode(mode)
            })
            modesStack.addArrangedSubview(btn)
        }
    }

    private func selectMode(_ mode: ModernAPIService.RecommendationFeedMode) {
        guard mode != selectedMode else {
            scrollToTopIfPossible()
            return
        }
        ThemeManager.shared.haptic()
        selectedMode = mode
        rebuildModePills()
        loadNextPage(reset: true)
    }

    // MARK: - Stacked 1-Column Widescreen CollectionView

    private func setupCollectionView() {
        let layout = UICollectionViewCompositionalLayout { _, env in
            let containerWidth = max(320, env.container.effectiveContentSize.width)
            // Single full-width stacked column on iPhone ("une au-dessus de l'autre"), 2 wide columns on iPad
            let columns = containerWidth >= 700 ? 2 : 1
            let horizontalPadding: CGFloat = 14
            let interItemSpacing: CGFloat = 12
            let availableWidth = containerWidth - (horizontalPadding * 2) - CGFloat(columns - 1) * interItemSpacing
            let cardWidth = floor(availableWidth / CGFloat(columns))
            let cardHeight = VideoCell.preferredHeight(forWidth: cardWidth)

            let item = NSCollectionLayoutItem(
                layoutSize: .init(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                                  heightDimension: .fractionalHeight(1.0))
            )
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: .init(widthDimension: .fractionalWidth(1.0),
                                  heightDimension: .absolute(cardHeight)),
                subitem: item,
                count: columns
            )
            group.interItemSpacing = .fixed(interItemSpacing)

            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = 14
            section.contentInsets = NSDirectionalEdgeInsets(
                top: 8,
                leading: horizontalPadding,
                bottom: 36,
                trailing: horizontalPadding
            )
            return section
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.showsVerticalScrollIndicator = true
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)

        refreshControl.tintColor = ThemeManager.shared.accentColor
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { [weak self] cv, ip, id in
            let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
            if let v = self?.videos.first(where: { $0.videoID == id }) {
                cell.configure(with: v)
            }
            return cell
        }
    }

    private func setupStatusViews() {
        let accent = ThemeManager.shared.accentColor

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textAlignment = .center
        statusLabel.textColor = .secondaryLabel
        statusLabel.font = .preferredFont(forTextStyle: .subheadline)
        statusLabel.numberOfLines = 0
        statusLabel.isHidden = true

        var retryCfg = UIButton.Configuration.filled()
        retryCfg.title = "Réessayer"
        retryCfg.image = UIImage(systemName: "arrow.clockwise")
        retryCfg.imagePadding = 6
        retryCfg.cornerStyle = .capsule
        retryCfg.baseBackgroundColor = accent
        retryCfg.baseForegroundColor = .white
        retryButton.configuration = retryCfg
        retryButton.translatesAutoresizingMaskIntoConstraints = false
        retryButton.isHidden = true
        retryButton.addTarget(self, action: #selector(onRefresh), for: .touchUpInside)

        bottomSpinner.translatesAutoresizingMaskIntoConstraints = false
        bottomSpinner.hidesWhenStopped = true
        bottomSpinner.color = accent

        view.addSubview(statusLabel)
        view.addSubview(retryButton)
        view.addSubview(bottomSpinner)

        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor, constant: -16),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),

            retryButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 14),
            retryButton.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),

            bottomSpinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            bottomSpinner.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10)
        ])
    }

    // MARK: - Infinite Data Loading

    private func loadNextPage(reset: Bool) {
        if reset {
            loadGeneration += 1
            page = 1
            videos = []
            seenIDs.removeAll()
            consecutiveEmptyHops = 0
            isLoading = false
            applySnapshot(animated: false)
        } else {
            guard !isLoading else { return }
        }

        isLoading = true
        let reqGen = loadGeneration
        let targetPage = page
        let mode = selectedMode

        if videos.isEmpty {
            statusLabel.text = "Chargement des suggestions…"
            statusLabel.isHidden = false
            retryButton.isHidden = true
        } else {
            bottomSpinner.startAnimating()
        }

        Task { [weak self] in
            do {
                let fetched = try await ModernAPIService.shared.fetchRecommendationsPage(mode: mode, page: targetPage)
                await MainActor.run { [weak self] in
                    guard let self = self, self.loadGeneration == reqGen else { return }
                    self.isLoading = false
                    self.refreshControl.endRefreshing()
                    self.bottomSpinner.stopAnimating()

                    var unique: [Video] = []
                    for v in fetched where !v.videoID.isEmpty {
                        if self.seenIDs.insert(v.videoID).inserted {
                            unique.append(v)
                        }
                    }

                    if !unique.isEmpty {
                        self.consecutiveEmptyHops = 0
                        self.videos.append(contentsOf: unique)
                        self.page = targetPage + 1
                        self.applySnapshot(animated: targetPage == 1)
                        self.statusLabel.isHidden = true
                        self.retryButton.isHidden = true
                    } else if self.consecutiveEmptyHops < 3 {
                        // Seamlessly hop to the next page so infinite scroll never stalls on duplicate batches
                        self.consecutiveEmptyHops += 1
                        self.page = targetPage + 1
                        self.loadNextPage(reset: false)
                    } else if self.videos.isEmpty {
                        self.statusLabel.text = "Aucune suggestion trouvée pour le moment."
                        self.statusLabel.isHidden = false
                        self.retryButton.isHidden = false
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self = self, self.loadGeneration == reqGen else { return }
                    self.isLoading = false
                    self.refreshControl.endRefreshing()
                    self.bottomSpinner.stopAnimating()
                    if self.videos.isEmpty {
                        self.statusLabel.text = "Connexion indisponible.\nVérifiez votre réseau et réessayez."
                        self.statusLabel.isHidden = false
                        self.retryButton.isHidden = false
                    }
                }
            }
        }
    }

    private func applySnapshot(animated: Bool) {
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0])
        snap.appendItems(videos.map(\.videoID), toSection: 0)
        dataSource.apply(snap, animatingDifferences: animated)
    }

    func scrollToTopIfPossible() {
        guard isViewLoaded, collectionView.contentOffset.y > 0 else { return }
        collectionView.setContentOffset(.zero, animated: true)
    }

    // MARK: - Actions & Notifications

    @objc private func onRefresh() {
        loadNextPage(reset: true)
    }

    @objc private func onQuickLockTap() {
        ThemeManager.shared.haptic(.medium)
        AppLockManager.shared.lockImmediately(startInCalculator: false)
    }

    @objc private func onSettingsChanged() {
        quickLockButton.isHidden = !AppSettings.shared.hasPasscode
    }

    @objc private func onAccentChanged() {
        let accent = ThemeManager.shared.accentColor
        quickLockButton.tintColor = accent
        refreshControl.tintColor = accent
        bottomSpinner.color = accent
        var rCfg = retryButton.configuration
        rCfg?.baseBackgroundColor = accent
        retryButton.configuration = rCfg
        rebuildModePills()
        collectionView.reloadData()
    }
}

// MARK: - UICollectionViewDelegate & Prefetching

extension SuggestionsViewController: UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
    func collectionView(_ cv: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        ThemeManager.shared.haptic()
        guard let id = dataSource.itemIdentifier(for: indexPath),
              let video = videos.first(where: { $0.videoID == id }) else { return }
        // Opening the fiche does NOT record Watch History (only pressing Lire inside does!)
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

    func collectionView(_ cv: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard !isLoading, !videos.isEmpty else { return }
        if indexPath.item >= max(0, videos.count - 8) {
            loadNextPage(reset: false)
        }
    }

    func collectionView(_ cv: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        guard AppSettings.shared.prefetchThumbnails else { return }
        for ip in indexPaths {
            guard let id = dataSource.itemIdentifier(for: ip),
                  let v = videos.first(where: { $0.videoID == id }),
                  let url = VideoCell.rankedThumbnailURLs(for: v).first else { continue }
            NativeImageLoader.shared.prefetch(with: url)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView, !isLoading, !videos.isEmpty else { return }
        guard scrollView.contentSize.height > scrollView.bounds.height else { return }
        if scrollView.contentOffset.y > scrollView.contentSize.height - scrollView.bounds.height - 520 {
            loadNextPage(reset: false)
        }
    }

    func collectionView(_ cv: UICollectionView,
                        contextMenuConfigurationForItemAt indexPath: IndexPath,
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let id = dataSource.itemIdentifier(for: indexPath),
              let v = videos.first(where: { $0.videoID == id }) else { return nil }

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let isSaved = UserBookmarks.shared.checkVideoBookmarksContain(v)
            let favAction = UIAction(
                title: isSaved ? "Retirer des favoris" : "Ajouter aux favoris",
                image: UIImage(systemName: isSaved ? "heart.slash" : "heart.fill")
            ) { _ in
                if isSaved {
                    UserBookmarks.shared.removeVideoBookmark(video: v)
                } else {
                    UserBookmarks.shared.saveVideoToBookmark(video: v)
                }
                if AccountSession.shared.isLoggedIn {
                    Task {
                        _ = await ModernAPIService.shared.toggleFavorite(viewKey: v.videoID, currentlyFavorited: isSaved)
                    }
                }
            }

            let openAction = UIAction(
                title: "Voir la fiche",
                image: UIImage(systemName: "info.circle")
            ) { [weak self] _ in
                self?.collectionView(cv, didSelectItemAt: indexPath)
            }

            return UIMenu(title: v.title ?? "Vidéo", children: [openAction, favAction])
        }
    }
}
