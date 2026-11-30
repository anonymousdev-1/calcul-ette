//
//  ShortiesViewController_V39.swift
//  unusable_app
//
//  V39: Onglet "Shorties" — lecteur vertical plein écran à swipe infini
//  alimenté par `JSON_SHORTIES` + `/shorties/get` (flux verticaux 9:16 720p/1080p),
//  avec un unique `AVPlayer` partagé (zéro fuite mémoire / chevauchement audio),
//  boucle automatique, accès direct au profil complet V38 et à la fiche vidéo.
//

import AVFoundation
import UIKit

private final class ShortiePlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        playerLayer.videoGravity = .resizeAspectFill
    }

    required init?(coder: NSCoder) { fatalError() }
}

private final class ShortiePageCell: UICollectionViewCell {
    static let reuseID = "ShortiePageCell_V39"

    let videoSurface = ShortiePlayerLayerView()
    let posterView = UIImageView()
    private let topScrim = CAGradientLayer()
    private let bottomScrim = CAGradientLayer()

    private let centerPauseBadge = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let centerPauseIcon = UIImageView()

    private let creatorRowButton = UIButton(type: .system)
    private let titleLabel = UILabel()

    private let avatarButton = UIButton(type: .custom)
    private let avatarImageView = UIImageView()
    private let likeStack = UIStackView()
    private let likeIcon = UIImageView()
    private let likeCountLabel = UILabel()
    private let favButton = UIButton(type: .system)
    private let fullVideoButton = UIButton(type: .system)
    private let progressBar = UIProgressView(progressViewStyle: .bar)

    var onSingleTapSurface: (() -> Void)?
    var onOpenCreator: (() -> Void)?
    var onToggleFavorite: (() -> Void)?
    var onOpenVideoSheet: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .black
        setupViews()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        topScrim.frame = CGRect(x: 0, y: 0, width: contentView.bounds.width, height: 140)
        bottomScrim.frame = CGRect(x: 0, y: max(0, contentView.bounds.height - 280), width: contentView.bounds.width, height: 280)
        CATransaction.commit()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        videoSurface.playerLayer.player = nil
        posterView.cancelImageLoad()
        posterView.image = nil
        posterView.alpha = 1
        avatarImageView.cancelImageLoad()
        avatarImageView.image = nil
        centerPauseBadge.alpha = 0
        progressBar.progress = 0
    }

    private func setupViews() {
        let accent = ThemeManager.shared.accentColor

        videoSurface.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(videoSurface)

        posterView.translatesAutoresizingMaskIntoConstraints = false
        posterView.contentMode = .scaleAspectFill
        posterView.clipsToBounds = true
        posterView.backgroundColor = .black
        contentView.addSubview(posterView)

        topScrim.colors = [UIColor.black.withAlphaComponent(0.55).cgColor, UIColor.clear.cgColor]
        bottomScrim.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.84).cgColor]
        contentView.layer.addSublayer(topScrim)
        contentView.layer.addSublayer(bottomScrim)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleSurfaceTap))
        contentView.addGestureRecognizer(tap)

        centerPauseBadge.translatesAutoresizingMaskIntoConstraints = false
        centerPauseBadge.layer.cornerRadius = 34
        centerPauseBadge.clipsToBounds = true
        centerPauseBadge.alpha = 0
        centerPauseBadge.isUserInteractionEnabled = false
        centerPauseIcon.translatesAutoresizingMaskIntoConstraints = false
        centerPauseIcon.image = UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 26, weight: .bold))
        centerPauseIcon.tintColor = .white
        centerPauseBadge.contentView.addSubview(centerPauseIcon)
        contentView.addSubview(centerPauseBadge)

        // Creator name + title at bottom-left
        var crCfg = UIButton.Configuration.plain()
        crCfg.contentInsets = .zero
        crCfg.baseForegroundColor = .white
        creatorRowButton.configuration = crCfg
        creatorRowButton.translatesAutoresizingMaskIntoConstraints = false
        creatorRowButton.contentHorizontalAlignment = .leading
        creatorRowButton.addTarget(self, action: #selector(handleCreatorTap), for: .touchUpInside)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 14, weight: .medium)
        titleLabel.textColor = UIColor.white.withAlphaComponent(0.92)
        titleLabel.numberOfLines = 3

        let infoStack = UIStackView(arrangedSubviews: [creatorRowButton, titleLabel])
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        infoStack.axis = .vertical
        infoStack.spacing = 6
        infoStack.alignment = .leading
        contentView.addSubview(infoStack)

        // Right-side Action Rail
        avatarButton.translatesAutoresizingMaskIntoConstraints = false
        avatarButton.addTarget(self, action: #selector(handleCreatorTap), for: .touchUpInside)

        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.clipsToBounds = true
        avatarImageView.backgroundColor = .darkGray
        avatarImageView.layer.cornerRadius = 23
        avatarImageView.layer.borderWidth = 2
        avatarImageView.layer.borderColor = UIColor.white.cgColor
        avatarImageView.isUserInteractionEnabled = false
        avatarButton.addSubview(avatarImageView)

        likeIcon.image = UIImage(systemName: "hand.thumbsup.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold))
        likeIcon.tintColor = .white
        likeIcon.contentMode = .scaleAspectFit
        likeCountLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        likeCountLabel.textColor = .white
        likeCountLabel.textAlignment = .center
        likeStack.axis = .vertical
        likeStack.spacing = 3
        likeStack.alignment = .center
        likeStack.addArrangedSubview(likeIcon)
        likeStack.addArrangedSubview(likeCountLabel)

        var favCfg = UIButton.Configuration.plain()
        favCfg.image = UIImage(systemName: "heart.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold))
        favCfg.imagePlacement = .top
        favCfg.imagePadding = 4
        favCfg.baseForegroundColor = .white
        favButton.configuration = favCfg
        favButton.addTarget(self, action: #selector(handleFavTap), for: .touchUpInside)

        var fullCfg = UIButton.Configuration.plain()
        fullCfg.image = UIImage(systemName: "arrow.up.left.and.arrow.down.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold))
        fullCfg.title = "Fiche"
        fullCfg.imagePlacement = .top
        fullCfg.imagePadding = 4
        fullCfg.baseForegroundColor = .white
        fullCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
            return out
        }
        fullVideoButton.configuration = fullCfg
        fullVideoButton.addTarget(self, action: #selector(handleFullVideoTap), for: .touchUpInside)

        let railStack = UIStackView(arrangedSubviews: [avatarButton, likeStack, favButton, fullVideoButton])
        railStack.translatesAutoresizingMaskIntoConstraints = false
        railStack.axis = .vertical
        railStack.spacing = 18
        railStack.alignment = .center
        contentView.addSubview(railStack)

        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.progressTintColor = accent
        progressBar.trackTintColor = UIColor.white.withAlphaComponent(0.24)
        contentView.addSubview(progressBar)

        NSLayoutConstraint.activate([
            videoSurface.topAnchor.constraint(equalTo: contentView.topAnchor),
            videoSurface.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            videoSurface.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            videoSurface.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            posterView.topAnchor.constraint(equalTo: contentView.topAnchor),
            posterView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            posterView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            posterView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            centerPauseBadge.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            centerPauseBadge.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            centerPauseBadge.widthAnchor.constraint(equalToConstant: 68),
            centerPauseBadge.heightAnchor.constraint(equalToConstant: 68),
            centerPauseIcon.centerXAnchor.constraint(equalTo: centerPauseBadge.contentView.centerXAnchor),
            centerPauseIcon.centerYAnchor.constraint(equalTo: centerPauseBadge.contentView.centerYAnchor),

            avatarButton.widthAnchor.constraint(equalToConstant: 46),
            avatarButton.heightAnchor.constraint(equalToConstant: 46),
            avatarImageView.topAnchor.constraint(equalTo: avatarButton.topAnchor),
            avatarImageView.bottomAnchor.constraint(equalTo: avatarButton.bottomAnchor),
            avatarImageView.leadingAnchor.constraint(equalTo: avatarButton.leadingAnchor),
            avatarImageView.trailingAnchor.constraint(equalTo: avatarButton.trailingAnchor),

            railStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            railStack.bottomAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.bottomAnchor, constant: -24),
            railStack.widthAnchor.constraint(equalToConstant: 62),

            infoStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            infoStack.trailingAnchor.constraint(equalTo: railStack.leadingAnchor, constant: -12),
            infoStack.bottomAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.bottomAnchor, constant: -22),

            progressBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            progressBar.bottomAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.bottomAnchor),
            progressBar.heightAnchor.constraint(equalToConstant: 2.5)
        ])
    }

    func configure(with item: ModernAPIService.ShortieItem, isFavorited: Bool) {
        let accent = ThemeManager.shared.accentColor
        progressBar.progressTintColor = accent

        var crCfg = creatorRowButton.configuration ?? .plain()
        let badgeSuffix = item.isVerified ? " ✓" : ""
        crCfg.title = "@\(item.creatorName)\(badgeSuffix)"
        crCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 16, weight: .bold)
            return out
        }
        creatorRowButton.configuration = crCfg

        titleLabel.text = item.title
        likeCountLabel.text = (item.likeText?.isEmpty == false) ? item.likeText : "Top"

        updateFavoriteAppearance(isFavorited: isFavorited, favoriteText: item.favoriteText)

        if let pStr = item.posterURL, let pURL = URL(string: pStr) {
            posterView.setImage(with: pURL, placeholder: nil)
        }
        let avatarPlaceholder = UIImage(systemName: "person.crop.circle.fill")?
            .withTintColor(.white, renderingMode: .alwaysOriginal)
        if let avStr = item.creatorAvatarURL, !avStr.isEmpty, let avURL = URL(string: avStr) {
            avatarImageView.contentMode = .scaleAspectFill
            avatarImageView.setImage(with: avURL, placeholder: avatarPlaceholder)
        } else {
            avatarImageView.contentMode = .center
            avatarImageView.image = avatarPlaceholder
        }
    }

    func updateFavoriteAppearance(isFavorited: Bool, favoriteText: String?) {
        let accent = ThemeManager.shared.accentColor
        var favCfg = favButton.configuration ?? .plain()
        favCfg.image = UIImage(
            systemName: isFavorited ? "heart.fill" : "heart",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold)
        )
        favCfg.title = (favoriteText?.isEmpty == false) ? favoriteText : "Favori"
        favCfg.baseForegroundColor = isFavorited ? accent : .white
        favCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
            return out
        }
        favButton.configuration = favCfg
    }

    func setPausedIndicator(_ paused: Bool) {
        UIView.animate(withDuration: 0.18) {
            self.centerPauseBadge.alpha = paused ? 1.0 : 0.0
        }
    }

    func setProgress(_ value: Float) {
        progressBar.setProgress(max(0, min(1, value)), animated: false)
    }

    @objc private func handleSurfaceTap() { onSingleTapSurface?() }
    @objc private func handleCreatorTap() { onOpenCreator?() }
    @objc private func handleFavTap() { onToggleFavorite?() }
    @objc private func handleFullVideoTap() { onOpenVideoSheet?() }
}

// MARK: - ShortiesViewController (V39)

final class ShortiesViewController: UIViewController {
    private let flowLayout = UICollectionViewFlowLayout()
    private var collectionView: UICollectionView!

    private let headerStack = UIStackView()
    private let badgeLabel = UILabel()
    private let muteButton = UIButton(type: .system)
    private let refreshButton = UIButton(type: .system)
    private let quickLockButton = UIButton(type: .system)

    private let loadingSpinner = UIActivityIndicatorView(style: .large)
    private let statusLabel = UILabel()
    private let retryButton = UIButton(type: .system)

    private var items: [ModernAPIService.ShortieItem] = []
    private var seenVkeys = Set<String>()
    private var currentIndex: Int = 0
    private var isFetchingBatch = false
    private var lastKnownBoundsSize: CGSize = .zero

    private let player = AVPlayer()
    private var activeVkey: String?
    private var activeCandidateIndex: Int = 0
    private var isManuallyPaused = false
    private var isMuted: Bool = AppSettings.shared.startVideosMuted

    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var timeObserverToken: Any?

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        player.automaticallyWaitsToMinimizeStalling = true
        player.isMuted = isMuted

        setupCollectionView()
        setupTopOverlay()
        setupStatusOverlay()
        setupObservers()

        fetchBatch(reset: true)
    }

    deinit {
        cleanupPlayerObservers()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        quickLockButton.isHidden = !AppSettings.shared.hasPasscode
        if items.isEmpty && !isFetchingBatch {
            fetchBatch(reset: true)
        } else if !isManuallyPaused {
            attachAndPlayCurrentCell()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        player.pause()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = collectionView.bounds.size
        if size.width > 0, size.height > 0, size != lastKnownBoundsSize {
            lastKnownBoundsSize = size
            flowLayout.itemSize = size
            flowLayout.invalidateLayout()
            if currentIndex < items.count {
                let offset = CGPoint(x: 0, y: CGFloat(currentIndex) * size.height)
                collectionView.setContentOffset(offset, animated: false)
            }
        }
    }

    // MARK: - Setup

    private func setupCollectionView() {
        flowLayout.scrollDirection = .vertical
        flowLayout.minimumLineSpacing = 0
        flowLayout.minimumInteritemSpacing = 0

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .black
        collectionView.isPagingEnabled = true
        collectionView.showsVerticalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.register(ShortiePageCell.self, forCellWithReuseIdentifier: ShortiePageCell.reuseID)

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    private func setupTopOverlay() {
        badgeLabel.font = .systemFont(ofSize: 20, weight: .bold)
        badgeLabel.textColor = .white
        badgeLabel.text = "Shorties"
        badgeLabel.layer.shadowColor = UIColor.black.cgColor
        badgeLabel.layer.shadowOpacity = 0.5
        badgeLabel.layer.shadowRadius = 4
        badgeLabel.layer.shadowOffset = CGSize(width: 0, height: 1)

        func stylePillButton(_ btn: UIButton, icon: String) {
            var cfg = UIButton.Configuration.filled()
            cfg.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold))
            cfg.cornerStyle = .capsule
            cfg.buttonSize = .small
            cfg.baseBackgroundColor = UIColor.black.withAlphaComponent(0.45)
            cfg.baseForegroundColor = .white
            btn.configuration = cfg
        }

        stylePillButton(refreshButton, icon: "arrow.clockwise")
        refreshButton.accessibilityLabel = "Rafraîchir les Shorties"
        refreshButton.addTarget(self, action: #selector(onRefreshTap), for: .touchUpInside)

        stylePillButton(muteButton, icon: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        muteButton.accessibilityLabel = "Activer ou couper le son"
        muteButton.addTarget(self, action: #selector(onMuteTap), for: .touchUpInside)

        stylePillButton(quickLockButton, icon: "lock.fill")
        quickLockButton.accessibilityLabel = "Verrouiller maintenant"
        quickLockButton.isHidden = !AppSettings.shared.hasPasscode
        quickLockButton.addTarget(self, action: #selector(onQuickLockTap), for: .touchUpInside)

        headerStack.translatesAutoresizingMaskIntoConstraints = false
        headerStack.axis = .horizontal
        headerStack.spacing = 8
        headerStack.alignment = .center
        headerStack.addArrangedSubview(badgeLabel)
        headerStack.addArrangedSubview(UIView())
        headerStack.addArrangedSubview(refreshButton)
        headerStack.addArrangedSubview(muteButton)
        headerStack.addArrangedSubview(quickLockButton)

        view.addSubview(headerStack)
        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            headerStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            headerStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14)
        ])
    }

    private func setupStatusOverlay() {
        let accent = ThemeManager.shared.accentColor
        loadingSpinner.translatesAutoresizingMaskIntoConstraints = false
        loadingSpinner.color = .white
        loadingSpinner.hidesWhenStopped = true

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .preferredFont(forTextStyle: .subheadline)
        statusLabel.textColor = UIColor.white.withAlphaComponent(0.85)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.isHidden = true

        var rCfg = UIButton.Configuration.filled()
        rCfg.title = "Réessayer"
        rCfg.image = UIImage(systemName: "arrow.clockwise")
        rCfg.imagePadding = 6
        rCfg.cornerStyle = .capsule
        rCfg.baseBackgroundColor = accent
        rCfg.baseForegroundColor = .white
        retryButton.configuration = rCfg
        retryButton.translatesAutoresizingMaskIntoConstraints = false
        retryButton.isHidden = true
        retryButton.addTarget(self, action: #selector(onRefreshTap), for: .touchUpInside)

        view.addSubview(loadingSpinner)
        view.addSubview(statusLabel)
        view.addSubview(retryButton)

        NSLayoutConstraint.activate([
            loadingSpinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingSpinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -14),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),

            retryButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 14),
            retryButton.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        ])
    }

    private func setupObservers() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(onPlayerDidFinishItem(_:)), name: .AVPlayerItemDidPlayToEndTime, object: nil)
        nc.addObserver(self, selector: #selector(onAppLocked), name: .didEngageAppLock, object: nil)
        nc.addObserver(self, selector: #selector(onAppLocked), name: UIApplication.willResignActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(onSettingsChanged), name: .didUpdateAppSettings, object: nil)

        timeObserverToken = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.2, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self = self,
                  let duration = self.player.currentItem?.duration,
                  duration.isNumeric, duration.seconds > 0.2 else { return }
            let pct = Float(time.seconds / duration.seconds)
            self.visibleActiveCell()?.setProgress(pct)
        }
    }

    private func cleanupPlayerObservers() {
        statusObservation?.invalidate()
        statusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        if let tok = timeObserverToken {
            player.removeTimeObserver(tok)
            timeObserverToken = nil
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    // MARK: - Data & Infinite Scroll

    private func fetchBatch(reset: Bool) {
        guard !isFetchingBatch else { return }
        isFetchingBatch = true

        if reset {
            player.pause()
            activeVkey = nil
            currentIndex = 0
            items.removeAll()
            seenVkeys.removeAll()
            collectionView.reloadData()
            loadingSpinner.startAnimating()
            statusLabel.isHidden = true
            retryButton.isHidden = true
        }

        Task { [weak self] in
            do {
                let batch = try await ModernAPIService.shared.fetchShortiesBatch(reset: reset)
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isFetchingBatch = false
                    self.loadingSpinner.stopAnimating()

                    var newItems: [ModernAPIService.ShortieItem] = []
                    for it in batch where self.seenVkeys.insert(it.vkey).inserted {
                        newItems.append(it)
                    }

                    if !newItems.isEmpty {
                        let startIdx = self.items.count
                        self.items.append(contentsOf: newItems)
                        if startIdx == 0 {
                            self.collectionView.reloadData()
                            self.collectionView.layoutIfNeeded()
                            self.attachAndPlayCurrentCell()
                        } else {
                            let indexPaths = (startIdx..<self.items.count).map { IndexPath(item: $0, section: 0) }
                            self.collectionView.performBatchUpdates {
                                self.collectionView.insertItems(at: indexPaths)
                            }
                        }
                        // Preload initial batch if small so user has plenty of runway
                        if self.items.count < 8 {
                            self.fetchBatch(reset: false)
                        }
                    } else if self.items.isEmpty {
                        self.statusLabel.text = "Aucun Shortie disponible pour le moment."
                        self.statusLabel.isHidden = false
                        self.retryButton.isHidden = false
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isFetchingBatch = false
                    self.loadingSpinner.stopAnimating()
                    if self.items.isEmpty {
                        self.statusLabel.text = "Impossible de charger les Shorties.\nVérifiez votre connexion."
                        self.statusLabel.isHidden = false
                        self.retryButton.isHidden = false
                    }
                }
            }
        }
    }

    // MARK: - Playback Coordination

    private func visibleActiveCell() -> ShortiePageCell? {
        collectionView.cellForItem(at: IndexPath(item: currentIndex, section: 0)) as? ShortiePageCell
    }

    private func attachAndPlayCurrentCell() {
        guard viewIfLoaded?.window != nil, presentedViewController == nil else { return }
        guard currentIndex >= 0, currentIndex < items.count else { return }
        let item = items[currentIndex]

        for visible in collectionView.visibleCells {
            if let sc = visible as? ShortiePageCell,
               collectionView.indexPath(for: sc)?.item != currentIndex {
                sc.videoSurface.playerLayer.player = nil
                sc.posterView.alpha = 1
                sc.setPausedIndicator(false)
            }
        }

        guard let cell = visibleActiveCell() else {
            DispatchQueue.main.async { [weak self] in
                self?.attachAndPlayCurrentCell()
            }
            return
        }

        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)

        cell.videoSurface.playerLayer.player = player
        player.isMuted = isMuted

        if activeVkey == item.vkey, player.currentItem != nil {
            if !isManuallyPaused {
                player.play()
                cell.setPausedIndicator(false)
            }
            return
        }

        activeVkey = item.vkey
        activeCandidateIndex = 0
        isManuallyPaused = false
        cell.setPausedIndicator(false)
        cell.setProgress(0)
        startCandidate(at: 0, for: item, in: cell)

        if currentIndex >= items.count - 3 {
            fetchBatch(reset: false)
        }
    }

    private func startCandidate(at idx: Int, for item: ModernAPIService.ShortieItem, in cell: ShortiePageCell) {
        guard idx < item.streamURLs.count else { return }
        activeCandidateIndex = idx
        let streamURL = item.streamURLs[idx]

        statusObservation?.invalidate()
        timeControlObservation?.invalidate()

        let playerItem = NativeMediaResourceLoader.directPlayerItem(
            for: streamURL,
            referer: "https://fr.pornhub.com/shorties"
        )
        playerItem.preferredForwardBufferDuration = 6.0

        statusObservation = playerItem.observe(\.status, options: [.new]) { [weak self] observed, _ in
            guard let self = self else { return }
            if observed.status == .failed {
                DispatchQueue.main.async {
                    guard self.activeVkey == item.vkey else { return }
                    let next = self.activeCandidateIndex + 1
                    if next < item.streamURLs.count, let activeCell = self.visibleActiveCell() {
                        self.startCandidate(at: next, for: item, in: activeCell)
                    }
                }
            }
        }

        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            guard let self = self else { return }
            if p.timeControlStatus == .playing {
                DispatchQueue.main.async {
                    guard self.activeVkey == item.vkey, let activeCell = self.visibleActiveCell() else { return }
                    UIView.animate(withDuration: 0.22) {
                        activeCell.posterView.alpha = 0
                    }
                }
            }
        }

        player.replaceCurrentItem(with: playerItem)
        if !isManuallyPaused, viewIfLoaded?.window != nil, presentedViewController == nil {
            player.play()
        }
    }

    // MARK: - Actions

    private func togglePlayPause() {
        ThemeManager.shared.haptic(.light)
        guard let cell = visibleActiveCell() else { return }
        if player.timeControlStatus == .playing {
            isManuallyPaused = true
            player.pause()
            cell.setPausedIndicator(true)
        } else {
            isManuallyPaused = false
            player.play()
            cell.setPausedIndicator(false)
        }
    }

    private func openCreatorProfile(for item: ModernAPIService.ShortieItem) {
        ThemeManager.shared.haptic()
        player.pause()
        let vc = ProfileDetailViewController()
        let prof = item.creatorProfile
        vc.profile = prof
        vc.kind = prof.kind
        vc.initialSubscribedState = AccountSession.shared.knownSubscriptionState(for: prof)
        vc.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            vc.sheetPresentationController?.detents = [.large()]
            vc.sheetPresentationController?.prefersGrabberVisible = true
            vc.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(vc, animated: true)
    }

    private func openFullVideoSheet(for item: ModernAPIService.ShortieItem) {
        ThemeManager.shared.haptic()
        player.pause()
        let detail = VideoDetailViewController()
        detail.video = item.asVideo
        detail.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            detail.sheetPresentationController?.detents = [.large()]
            detail.sheetPresentationController?.prefersGrabberVisible = true
            detail.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(detail, animated: true)
    }

    private func toggleFavorite(for item: ModernAPIService.ShortieItem, in cell: ShortiePageCell) {
        ThemeManager.shared.haptic(.medium)
        let v = item.asVideo
        let wasSaved = UserBookmarks.shared.checkVideoBookmarksContain(v)
        let nowSaved = !wasSaved
        if nowSaved {
            UserBookmarks.shared.saveVideoToBookmark(video: v)
        } else {
            UserBookmarks.shared.removeVideoBookmark(video: v)
        }
        cell.updateFavoriteAppearance(isFavorited: nowSaved, favoriteText: item.favoriteText)

        if AccountSession.shared.isLoggedIn {
            Task {
                _ = await ModernAPIService.shared.toggleFavorite(viewKey: item.vkey, currentlyFavorited: wasSaved)
            }
        }
    }

    func scrollToTopIfPossible() {
        guard isViewLoaded, !items.isEmpty else { return }
        if currentIndex > 0 {
            currentIndex = 0
            collectionView.setContentOffset(.zero, animated: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
                self?.attachAndPlayCurrentCell()
            }
        } else {
            fetchBatch(reset: true)
        }
    }

    @objc private func onMuteTap() {
        ThemeManager.shared.haptic(.light)
        isMuted.toggle()
        player.isMuted = isMuted
        var cfg = muteButton.configuration
        cfg?.image = UIImage(
            systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)
        )
        muteButton.configuration = cfg
    }

    @objc private func onRefreshTap() {
        ThemeManager.shared.haptic()
        fetchBatch(reset: true)
    }

    @objc private func onQuickLockTap() {
        ThemeManager.shared.haptic(.medium)
        player.pause()
        AppLockManager.shared.lockImmediately(startInCalculator: false)
    }

    @objc private func onPlayerDidFinishItem(_ note: Notification) {
        guard let finished = note.object as? AVPlayerItem,
              finished === player.currentItem else { return }
        player.seek(to: .zero)
        if !isManuallyPaused, viewIfLoaded?.window != nil, presentedViewController == nil {
            player.play()
        }
    }

    @objc private func onAppLocked() {
        player.pause()
    }

    @objc private func onSettingsChanged() {
        quickLockButton.isHidden = !AppSettings.shared.hasPasscode
    }
}

// MARK: - UICollectionViewDataSource, Delegate & Prefetching

extension ShortiesViewController: UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ cv: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = cv.dequeueReusableCell(withReuseIdentifier: ShortiePageCell.reuseID, for: indexPath) as! ShortiePageCell
        let item = items[indexPath.item]
        let isFav = UserBookmarks.shared.checkVideoBookmarksContain(item.asVideo)
        cell.configure(with: item, isFavorited: isFav)

        cell.onSingleTapSurface = { [weak self] in
            self?.togglePlayPause()
        }
        cell.onOpenCreator = { [weak self] in
            self?.openCreatorProfile(for: item)
        }
        cell.onToggleFavorite = { [weak self, weak cell] in
            guard let self = self, let cell = cell else { return }
            self.toggleFavorite(for: item, in: cell)
        }
        cell.onOpenVideoSheet = { [weak self] in
            self?.openFullVideoSheet(for: item)
        }
        return cell
    }

    func collectionView(_ cv: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths where ip.item < items.count {
            if let pStr = items[ip.item].posterURL, let pURL = URL(string: pStr) {
                NativeImageLoader.shared.prefetch(with: pURL)
            }
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        syncCurrentPageAfterScroll()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        syncCurrentPageAfterScroll()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            syncCurrentPageAfterScroll()
        }
    }

    private func syncCurrentPageAfterScroll() {
        let pageHeight = max(1, collectionView.bounds.height)
        let newIndex = max(0, min(items.count - 1, Int(round(collectionView.contentOffset.y / pageHeight))))
        if newIndex != currentIndex {
            currentIndex = newIndex
            isManuallyPaused = false
        }
        attachAndPlayCurrentCell()
    }
}
