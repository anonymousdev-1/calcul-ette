//
//  ProfileDetailViewController_V36.swift
//  unusable_app
//
//  V36: Native profile detail — fixes all subscribe/unsubscribe desync bugs:
//    - Immediately reflects known subscription state (`initialSubscribedState` or
//      `AccountSession.shared.knownSubscriptionState`) so subscribed accounts show
//      "Abonné ✓" right away instead of "S'abonner".
//    - Passes `currentlySubscribed` to `toggleSubscription` (`phub.js` `subscribeAjax`
//      parity via `POST data-subscribe-url` / `data-unsubscribe-url`) so unsubscribing
//      works on the very first tap across Stars, Models, Channels, and Users.
//    - Dynamic accent color & context menus on profile videos.
//

import UIKit

final class ProfileDetailViewController: UIViewController {
    var profile: ProfileResult!
    var kind: ProfileKind = .pornstars
    /// Optional explicit subscription state passed by caller (e.g. `true` from `Abonnements`).
    var initialSubscribedState: Bool?

    private let headerView = UIView()
    private let avatarView = UIImageView()
    private let nameLabel = UILabel()
    private let statsLabel = UILabel()
    private let subscribeButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private let refreshControl = UIRefreshControl()
    private let statusLabel = UILabel()

    private var videos: [Video] = []
    private var page = 1
    private var loading = false
    private var lastPage = false
    private var isSubscribed: Bool?
    private var canSubscribe = true

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        if AccountSession.shared.isLoggedIn {
            isSubscribed = initialSubscribedState ?? AccountSession.shared.knownSubscriptionState(for: profile)
        }

        setupHeader()
        updateSubscribeButtonAppearance()
        setupCollectionView()
        setupStatusLabel()
        loadLiveProfileState()
        loadPage(reset: true)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onSubscriptionsUpdatedExternally),
            name: .didUpdateAccountSubscriptions,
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

    // MARK: - Header

    private func setupHeader() {
        let accent = ThemeManager.shared.accentColor
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.backgroundColor = .secondarySystemGroupedBackground
        view.addSubview(headerView)

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.contentMode = .scaleAspectFill
        avatarView.clipsToBounds = true
        avatarView.backgroundColor = .tertiarySystemGroupedBackground
        avatarView.layer.cornerRadius = 36
        avatarView.layer.borderWidth = 2
        avatarView.layer.borderColor = accent.withAlphaComponent(0.6).cgColor
        avatarView.layer.minificationFilter = .trilinear

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .systemFont(ofSize: 21, weight: .bold)
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 2
        nameLabel.text = profile.name
        nameLabel.adjustsFontForContentSizeCategory = true

        statsLabel.translatesAutoresizingMaskIntoConstraints = false
        statsLabel.font = .preferredFont(forTextStyle: .footnote)
        statsLabel.adjustsFontForContentSizeCategory = true
        statsLabel.textColor = .secondaryLabel
        updateStatsText(extraSubscribers: nil)

        var subCfg = UIButton.Configuration.filled()
        subCfg.title = "S'abonner"
        subCfg.image = UIImage(systemName: "bell.badge")
        subCfg.imagePadding = 6
        subCfg.buttonSize = .medium
        subCfg.cornerStyle = .capsule
        subCfg.baseBackgroundColor = accent
        subCfg.baseForegroundColor = .white
        subscribeButton.configuration = subCfg
        subscribeButton.translatesAutoresizingMaskIntoConstraints = false
        subscribeButton.addTarget(self, action: #selector(onSubscribeTap), for: .touchUpInside)

        var closeCfg = UIButton.Configuration.filled()
        closeCfg.image = UIImage(systemName: "xmark")
        closeCfg.baseBackgroundColor = UIColor.tertiarySystemBackground
        closeCfg.baseForegroundColor = .label
        closeCfg.cornerStyle = .capsule
        closeCfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        closeButton.configuration = closeCfg
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.accessibilityLabel = "Fermer"
        closeButton.addTarget(self, action: #selector(onCloseTap), for: .touchUpInside)

        headerView.addSubview(avatarView)
        headerView.addSubview(nameLabel)
        headerView.addSubview(statsLabel)
        headerView.addSubview(subscribeButton)
        headerView.addSubview(closeButton)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            avatarView.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 16),
            avatarView.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 16),
            avatarView.bottomAnchor.constraint(lessThanOrEqualTo: headerView.bottomAnchor, constant: -16),
            avatarView.widthAnchor.constraint(equalToConstant: 72),
            avatarView.heightAnchor.constraint(equalToConstant: 72),

            closeButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -16),
            closeButton.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 16),
            closeButton.widthAnchor.constraint(equalToConstant: 44),
            closeButton.heightAnchor.constraint(equalToConstant: 44),

            nameLabel.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 14),
            nameLabel.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -10),
            nameLabel.topAnchor.constraint(equalTo: avatarView.topAnchor, constant: 2),

            statsLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            statsLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),
            statsLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 3),

            subscribeButton.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            subscribeButton.topAnchor.constraint(equalTo: statsLabel.bottomAnchor, constant: 8),
            subscribeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
            subscribeButton.bottomAnchor.constraint(equalTo: headerView.bottomAnchor, constant: -14)
        ])

        setAvatarImage(urlString: profile.avatarURL)
    }

    private func setAvatarImage(urlString: String?) {
        let symbolName: String
        switch kind {
        case .channels: symbolName = "tv.circle.fill"
        case .models: symbolName = "sparkles"
        case .pornstars: symbolName = "person.crop.circle.fill"
        }
        let placeholder = UIImage(systemName: symbolName)?
            .withTintColor(ThemeManager.shared.accentColor.withAlphaComponent(0.75), renderingMode: .alwaysOriginal)

        if let raw = urlString, !raw.isEmpty, let url = URL(string: raw) {
            avatarView.contentMode = .scaleAspectFill
            avatarView.setImage(with: url, placeholder: placeholder) { [weak self] img in
                self?.avatarView.contentMode = (img == nil) ? .center : .scaleAspectFill
            }
        } else {
            avatarView.contentMode = .center
            avatarView.image = placeholder
        }
    }

    private func updateStatsText(extraSubscribers: String?) {
        var bits = [kind.label]
        if let c = profile.videoCountText, !c.isEmpty { bits.append(c) }
        if let v = profile.viewsText, !v.isEmpty { bits.append(v) }
        if let s = extraSubscribers, !s.isEmpty {
            let lower = (profile.viewsText ?? "").lowercased()
            if !lower.contains("abonné") && !lower.contains("sub") {
                bits.append("\(s) abonnés")
            }
        }
        statsLabel.text = bits.joined(separator: " · ")
    }

    private func updateSubscribeButtonAppearance() {
        let accent = ThemeManager.shared.accentColor
        var cfg = subscribeButton.configuration ?? .filled()
        if !canSubscribe {
            cfg.title = "Compte privé"
            cfg.image = UIImage(systemName: "lock.fill")
            cfg.baseBackgroundColor = .tertiarySystemFill
            cfg.baseForegroundColor = .secondaryLabel
            subscribeButton.isEnabled = false
        } else if isSubscribed == true {
            cfg.title = "Abonné ✓"
            cfg.image = UIImage(systemName: "bell.fill")
            cfg.baseBackgroundColor = .secondarySystemFill
            cfg.baseForegroundColor = accent
            subscribeButton.isEnabled = true
            subscribeButton.accessibilityHint = "Touchez pour vous désabonner"
        } else {
            cfg.title = "S'abonner"
            cfg.image = UIImage(systemName: "bell.badge")
            cfg.baseBackgroundColor = accent
            cfg.baseForegroundColor = .white
            subscribeButton.isEnabled = true
            subscribeButton.accessibilityHint = "Touchez pour vous abonner"
        }
        subscribeButton.configuration = cfg
    }

    private func loadLiveProfileState() {
        let p = profile!
        let k = kind
        Task { [weak self] in
            guard let state = await ModernAPIService.shared.profilePageStatus(for: p, kind: k) else { return }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.canSubscribe = state.canSubscribe
                if AccountSession.shared.isLoggedIn && state.isAuthenticatedRead {
                    if state.isSubscribed {
                        self.isSubscribed = true
                        AccountSession.shared.recordSubscriptionChange(self.profile, isSubscribed: true)
                    } else if self.initialSubscribedState == true {
                        // Opened directly from `Abonnements` — keep `true` even if CDN HTML lags.
                        self.isSubscribed = true
                    } else if let known = AccountSession.shared.knownSubscriptionState(for: self.profile) {
                        self.isSubscribed = known
                    } else {
                        self.isSubscribed = false
                    }
                }
                self.updateSubscribeButtonAppearance()

                if (self.profile.avatarURL ?? "").isEmpty, let avatar = state.avatarURL, !avatar.isEmpty {
                    self.profile = ProfileResult(
                        id: self.profile.id,
                        name: self.profile.name,
                        kind: self.profile.kind,
                        avatarURL: avatar,
                        videoCountText: self.profile.videoCountText,
                        viewsText: self.profile.viewsText,
                        path: self.profile.path
                    )
                    self.setAvatarImage(urlString: avatar)
                }
                if let subs = state.subscribersText, !subs.isEmpty {
                    self.updateStatsText(extraSubscribers: subs)
                }
            }
        }
    }

    @objc private func onSubscriptionsUpdatedExternally() {
        guard AccountSession.shared.isLoggedIn,
              let known = AccountSession.shared.knownSubscriptionState(for: profile) else { return }
        if isSubscribed != known {
            isSubscribed = known
            initialSubscribedState = known
            updateSubscribeButtonAppearance()
        }
    }

    @objc private func onAccentChanged() {
        let accent = ThemeManager.shared.accentColor
        avatarView.layer.borderColor = accent.withAlphaComponent(0.6).cgColor
        refreshControl.tintColor = accent
        updateSubscribeButtonAppearance()
    }

    // MARK: - Grid

    private func setupCollectionView() {
        let layout = UICollectionViewCompositionalLayout { _, env in
            let containerWidth = max(320, env.container.effectiveContentSize.width)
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
            s.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 24, trailing: 10)
            return s
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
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
            if let v = self?.videos.first(where: { $0.videoID == id }) { cell.configure(with: v) }
            return cell
        }
    }

    private func setupStatusLabel() {
        view.addSubview(statusLabel)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textAlignment = .center
        statusLabel.textColor = .secondaryLabel
        statusLabel.font = .preferredFont(forTextStyle: .subheadline)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.numberOfLines = 0
        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])
    }

    // MARK: - Data

    private func loadPage(reset: Bool) {
        guard !loading else { return }
        if reset {
            page = 1
            videos = []
            lastPage = false
            applySnapshot()
        }
        loading = true
        if videos.isEmpty {
            statusLabel.text = "Chargement des vidéos…"
            statusLabel.isHidden = false
        }

        let currentProfile = profile!
        let currentKind = kind
        let pg = page

        Task { [weak self] in
            do {
                let found = try await ModernAPIService.shared.profileVideos(for: currentProfile, kind: currentKind, page: pg)
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.loading = false
                    self.refreshControl.endRefreshing()
                    let known = Set(self.videos.map { $0.videoID })
                    let unique = found.filter { !known.contains($0.videoID) }
                    self.videos.append(contentsOf: unique)
                    self.lastPage = found.count < 12 || unique.isEmpty
                    self.applySnapshot()
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.loading = false
                    self.refreshControl.endRefreshing()
                    if pg > 1 || !self.videos.isEmpty {
                        self.lastPage = true
                        self.statusLabel.isHidden = true
                    } else {
                        self.statusLabel.text = error.localizedDescription
                        self.statusLabel.isHidden = false
                    }
                }
            }
        }
    }

    private func applySnapshot() {
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0])
        snap.appendItems(videos.map { $0.videoID }, toSection: 0)
        dataSource.apply(snap, animatingDifferences: false)
        if videos.isEmpty && !loading {
            statusLabel.text = "Aucune vidéo trouvée pour ce profil."
            statusLabel.isHidden = false
        } else if !videos.isEmpty {
            statusLabel.isHidden = true
        }
    }

    // MARK: - Actions

    @objc private func onRefresh() {
        loadLiveProfileState()
        loadPage(reset: true)
    }

    @objc private func onCloseTap() {
        ThemeManager.shared.haptic()
        dismiss(animated: true)
    }

    @objc private func onSubscribeTap() {
        ThemeManager.shared.haptic()

        guard AccountSession.shared.isLoggedIn else {
            let alert = UIAlertController(
                title: "Connexion requise",
                message: "Connectez-vous à votre compte pour vous abonner à \(profile.name).",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
            alert.addAction(UIAlertAction(title: "Se connecter", style: .default) { [weak self] _ in
                guard let self = self else { return }
                let login = LoginViewController()
                login.delegate = self
                self.present(login, animated: true)
            })
            present(alert, animated: true)
            return
        }

        var loadingCfg = subscribeButton.configuration
        loadingCfg?.showsActivityIndicator = true
        subscribeButton.configuration = loadingCfg
        subscribeButton.isEnabled = false

        let p = profile!
        let k = kind
        let currentState = isSubscribed

        Task { [weak self] in
            let res = await ModernAPIService.shared.toggleSubscription(
                profile: p,
                kind: k,
                currentlySubscribed: currentState
            )
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.subscribeButton.isEnabled = true
                var cfg = self.subscribeButton.configuration
                cfg?.showsActivityIndicator = false
                self.subscribeButton.configuration = cfg

                if res.ok {
                    ThemeManager.shared.haptic(.medium)
                    self.isSubscribed = res.isSubscribed
                    self.initialSubscribedState = res.isSubscribed
                    self.updateSubscribeButtonAppearance()
                }
                self.showToast(res.message)
            }
        }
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

extension ProfileDetailViewController: LoginViewControllerDelegate {
    func loginDidSucceed() {
        dismiss(animated: true) { [weak self] in
            self?.loadLiveProfileState()
        }
    }

    func loginDidCancel() {
        dismiss(animated: true)
    }
}

extension ProfileDetailViewController: UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        ThemeManager.shared.haptic()
        guard let id = dataSource.itemIdentifier(for: ip),
              let v = videos.first(where: { $0.videoID == id }) else { return }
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

    func collectionView(_ cv: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths {
            guard let id = dataSource.itemIdentifier(for: ip),
                  let v = videos.first(where: { $0.videoID == id }),
                  let url = VideoCell.rankedThumbnailURLs(for: v).first else { continue }
            NativeImageLoader.shared.prefetch(with: url)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView, !loading, !lastPage else { return }
        guard scrollView.contentSize.height > scrollView.bounds.height else { return }
        if scrollView.contentOffset.y > scrollView.contentSize.height - scrollView.bounds.height - 300 {
            page += 1
            loadPage(reset: false)
        }
    }
}
