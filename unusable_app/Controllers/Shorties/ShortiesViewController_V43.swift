//
//  ShortiesViewController_V43.swift
//  unusable_app
//
//  V43 (bêta) : chaque Shortie lu pendant un enregistrement caméra est ajouté à la liste
//  « vidéos d'origine » ; incrustation possible de la vidéo dans l'enregistrement ;
//  iPad / écrans larges : la vidéo est entière (pas recadrée) ; signale la lecture au
//  moteur de téléchargement intelligent (ralentit / met en pause les téléchargements).
//
//  V41 (bêta) : gestes de vitesse revus
//    • Maintenir un côté → 2× (temporaire)
//    • Maintenir + glisser ↓ → 2× BLOQUÉ
//    • Re-maintenir alors que c'est bloqué → aucun changement (reste en 2×)
//    • Re-maintenir + glisser ↓ → retour à 1×
//    • Glisser vers la gauche → profil du créateur (comme TikTok)
//    • « Télécharger hors ligne » dans le menu
//
//  V40: Shorties façon TikTok / Instagram
//    • La vidéo s'arrête au-dessus de la barre d'onglets (le bas n'est plus masqué)
//    • Appui long sur le côté gauche/droit → 2× ; en glissant vers le bas → 2× verrouillé
//    • Appui long au centre (ou bouton « ••• ») → menu vitesse personnalisée + options
//    • Double-tap → favori avec animation cœur ; barre de progression déplaçable
//    • Pré-téléchargement via `HLSCacheProxy` + préchargement des Shorties suivants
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
    static let reuseID = "ShortiePageCell_V41"

    let videoSurface = ShortiePlayerLayerView()
    let posterView = UIImageView()
    private let topScrim = CAGradientLayer()
    private let bottomScrim = CAGradientLayer()

    private let centerPauseBadge = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let centerPauseIcon = UIImageView()
    private let bufferingSpinner = UIActivityIndicatorView(style: .medium)

    private let creatorRowButton = UIButton(type: .system)
    private let titleLabel = UILabel()

    private let avatarButton = UIButton(type: .custom)
    private let avatarImageView = UIImageView()
    private let likeStack = UIStackView()
    private let likeIcon = UIImageView()
    private let likeCountLabel = UILabel()
    private let favButton = UIButton(type: .system)
    private let fullVideoButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)

    let scrubber = UISlider()
    private let scrubTimeLabel = UILabel()
    private(set) var isScrubbing = false

    var onOpenCreator: (() -> Void)?
    var onToggleFavorite: (() -> Void)?
    var onOpenVideoSheet: (() -> Void)?
    var onMore: (() -> Void)?
    var onScrubBegan: (() -> Void)?
    var onScrubChanged: ((Float) -> Void)?
    var onScrubEnded: ((Float) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .black
        setupViews()
    }

    required init?(coder: NSCoder) { fatalError() }

    private var wantsFill = true

    override func layoutSubviews() {
        super.layoutSubviews()
        applyGravity()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        topScrim.frame = CGRect(x: 0, y: 0, width: contentView.bounds.width, height: 140)
        bottomScrim.frame = CGRect(x: 0, y: max(0, contentView.bounds.height - 260), width: contentView.bounds.width, height: 260)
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
        bufferingSpinner.stopAnimating()
        scrubber.value = 0
        isScrubbing = false
        scrubTimeLabel.alpha = 0
    }

    private static let thumbSmall: UIImage = makeThumb(diameter: 10)
    private static let thumbLarge: UIImage = makeThumb(diameter: 18)

    private static func makeThumb(diameter: CGFloat) -> UIImage {
        let size = CGSize(width: diameter + 8, height: diameter + 8)
        return UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(x: 4, y: 4, width: diameter, height: diameter)).fill()
        }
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
        bottomScrim.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.78).cgColor]
        contentView.layer.addSublayer(topScrim)
        contentView.layer.addSublayer(bottomScrim)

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

        bufferingSpinner.translatesAutoresizingMaskIntoConstraints = false
        bufferingSpinner.color = .white
        bufferingSpinner.hidesWhenStopped = true
        contentView.addSubview(bufferingSpinner)

        var crCfg = UIButton.Configuration.plain()
        crCfg.contentInsets = .zero
        crCfg.baseForegroundColor = .white
        creatorRowButton.configuration = crCfg
        creatorRowButton.contentHorizontalAlignment = .leading
        creatorRowButton.addTarget(self, action: #selector(handleCreatorTap), for: .touchUpInside)

        titleLabel.font = .systemFont(ofSize: 14, weight: .medium)
        titleLabel.textColor = UIColor.white.withAlphaComponent(0.92)
        titleLabel.numberOfLines = 2
        titleLabel.layer.shadowColor = UIColor.black.cgColor
        titleLabel.layer.shadowOpacity = 0.4
        titleLabel.layer.shadowRadius = 3
        titleLabel.layer.shadowOffset = .zero

        let infoStack = UIStackView(arrangedSubviews: [creatorRowButton, titleLabel])
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        infoStack.axis = .vertical
        infoStack.spacing = 4
        infoStack.alignment = .leading
        contentView.addSubview(infoStack)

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

        fullVideoButton.configuration = Self.railConfig(symbol: "rectangle.portrait.and.arrow.right", title: "Fiche")
        fullVideoButton.addTarget(self, action: #selector(handleFullVideoTap), for: .touchUpInside)

        moreButton.configuration = Self.railConfig(symbol: "ellipsis", title: "Vitesse")
        moreButton.addTarget(self, action: #selector(handleMoreTap), for: .touchUpInside)
        moreButton.accessibilityLabel = "Vitesse et options"

        let railStack = UIStackView(arrangedSubviews: [avatarButton, likeStack, favButton, fullVideoButton, moreButton])
        railStack.translatesAutoresizingMaskIntoConstraints = false
        railStack.axis = .vertical
        railStack.spacing = 16
        railStack.alignment = .center
        contentView.addSubview(railStack)

        scrubber.translatesAutoresizingMaskIntoConstraints = false
        scrubber.minimumValue = 0
        scrubber.maximumValue = 1
        scrubber.minimumTrackTintColor = accent
        scrubber.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.25)
        scrubber.setThumbImage(Self.thumbSmall, for: .normal)
        scrubber.setThumbImage(Self.thumbLarge, for: .highlighted)
        scrubber.addTarget(self, action: #selector(scrubDown), for: .touchDown)
        scrubber.addTarget(self, action: #selector(scrubMoved), for: .valueChanged)
        scrubber.addTarget(self, action: #selector(scrubUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        contentView.addSubview(scrubber)

        scrubTimeLabel.translatesAutoresizingMaskIntoConstraints = false
        scrubTimeLabel.font = .monospacedDigitSystemFont(ofSize: 22, weight: .bold)
        scrubTimeLabel.textColor = .white
        scrubTimeLabel.alpha = 0
        scrubTimeLabel.layer.shadowColor = UIColor.black.cgColor
        scrubTimeLabel.layer.shadowOpacity = 0.6
        scrubTimeLabel.layer.shadowRadius = 4
        scrubTimeLabel.layer.shadowOffset = .zero
        contentView.addSubview(scrubTimeLabel)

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

            bufferingSpinner.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            bufferingSpinner.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            avatarButton.widthAnchor.constraint(equalToConstant: 46),
            avatarButton.heightAnchor.constraint(equalToConstant: 46),
            avatarImageView.topAnchor.constraint(equalTo: avatarButton.topAnchor),
            avatarImageView.bottomAnchor.constraint(equalTo: avatarButton.bottomAnchor),
            avatarImageView.leadingAnchor.constraint(equalTo: avatarButton.leadingAnchor),
            avatarImageView.trailingAnchor.constraint(equalTo: avatarButton.trailingAnchor),

            scrubber.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 6),
            scrubber.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -6),
            scrubber.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -2),
            scrubber.heightAnchor.constraint(equalToConstant: 26),

            scrubTimeLabel.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            scrubTimeLabel.bottomAnchor.constraint(equalTo: scrubber.topAnchor, constant: -40),

            railStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -10),
            railStack.bottomAnchor.constraint(equalTo: scrubber.topAnchor, constant: -10),
            railStack.widthAnchor.constraint(equalToConstant: 64),

            infoStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            infoStack.trailingAnchor.constraint(equalTo: railStack.leadingAnchor, constant: -10),
            infoStack.bottomAnchor.constraint(equalTo: scrubber.topAnchor, constant: -8)
        ])
    }

    private static func railConfig(symbol: String, title: String) -> UIButton.Configuration {
        var cfg = UIButton.Configuration.plain()
        cfg.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold))
        cfg.title = title
        cfg.imagePlacement = .top
        cfg.imagePadding = 4
        cfg.baseForegroundColor = .white
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
            return out
        }
        return cfg
    }

    func configure(with item: ModernAPIService.ShortieItem, isFavorited: Bool, fillScreen: Bool) {
        scrubber.minimumTrackTintColor = ThemeManager.shared.accentColor
        setFillScreen(fillScreen)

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

    func setFillScreen(_ fill: Bool) {
        wantsFill = fill
        applyGravity()
    }

    /// Écran large (iPad, paysage) : jamais de recadrage, la vidéo reste entière.
    private func applyGravity() {
        let b = contentView.bounds
        let wide = b.height > 0 && b.width > b.height * 0.8
        let fill = wantsFill && !wide
        let gravity: AVLayerVideoGravity = fill ? .resizeAspectFill : .resizeAspect
        if videoSurface.playerLayer.videoGravity != gravity {
            videoSurface.playerLayer.videoGravity = gravity
        }
        posterView.contentMode = fill ? .scaleAspectFill : .scaleAspectFit
    }

    func setRateBadge(_ rate: Float) {
        var cfg = moreButton.configuration ?? .plain()
        cfg.title = abs(rate - 1.0) < 0.001 ? "Vitesse" : PlaybackSpeedSheetViewController.badge(rate)
        moreButton.configuration = cfg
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

    func setBuffering(_ buffering: Bool) {
        if buffering { bufferingSpinner.startAnimating() } else { bufferingSpinner.stopAnimating() }
    }

    func setProgress(_ value: Float) {
        guard !isScrubbing else { return }
        scrubber.setValue(max(0, min(1, value)), animated: false)
    }

    func setScrubTime(current: Double, total: Double) {
        func fmt(_ t: Double) -> String {
            let s = max(0, Int(t.rounded()))
            return String(format: "%d:%02d", s / 60, s % 60)
        }
        scrubTimeLabel.text = "\(fmt(current)) / \(fmt(total))"
    }

    func showHeartBurst(at point: CGPoint) {
        let heart = UIImageView(image: UIImage(systemName: "heart.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 86, weight: .bold)))
        heart.tintColor = ThemeManager.shared.accentColor
        heart.layer.shadowColor = UIColor.black.cgColor
        heart.layer.shadowOpacity = 0.35
        heart.layer.shadowRadius = 8
        heart.sizeToFit()
        heart.center = point
        heart.transform = CGAffineTransform(scaleX: 0.3, y: 0.3).rotated(by: CGFloat.random(in: -0.35...0.35))
        heart.alpha = 0
        contentView.addSubview(heart)
        UIView.animate(withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.5, initialSpringVelocity: 0.8, options: []) {
            heart.alpha = 1
            heart.transform = heart.transform.scaledBy(x: 3.6, y: 3.6)
        } completion: { _ in
            UIView.animate(withDuration: 0.4, delay: 0.25, options: [.curveEaseIn]) {
                heart.alpha = 0
                heart.center.y -= 90
                heart.transform = heart.transform.scaledBy(x: 1.3, y: 1.3)
            } completion: { _ in
                heart.removeFromSuperview()
            }
        }
    }

    @objc private func scrubDown() {
        isScrubbing = true
        UIView.animate(withDuration: 0.15) { self.scrubTimeLabel.alpha = 1 }
        onScrubBegan?()
    }

    @objc private func scrubMoved() {
        onScrubChanged?(scrubber.value)
    }

    @objc private func scrubUp() {
        isScrubbing = false
        UIView.animate(withDuration: 0.25) { self.scrubTimeLabel.alpha = 0 }
        onScrubEnded?(scrubber.value)
    }

    @objc private func handleCreatorTap() { onOpenCreator?() }
    @objc private func handleFavTap() { onToggleFavorite?() }
    @objc private func handleFullVideoTap() { onOpenVideoSheet?() }
    @objc private func handleMoreTap() { onMore?() }
}

// MARK: - ShortiesViewController (V40)

final class ShortiesViewController: UIViewController, UIGestureRecognizerDelegate {
    private let flowLayout = UICollectionViewFlowLayout()
    private var collectionView: UICollectionView!

    private let headerStack = UIStackView()
    private let badgeLabel = UILabel()
    private let muteButton = UIButton(type: .system)
    private let refreshButton = UIButton(type: .system)
    private let quickLockButton = UIButton(type: .system)
    private let speedPill = SpeedBoostPillView()
    /// V42 : filmer pendant les Shorties (l'enregistrement continue d'un Shortie à l'autre).
    private let cameraHUD = CameraRecordingHUD(style: .pill)
    private let stallDetector = PlaybackStallDetector()

    private let loadingSpinner = UIActivityIndicatorView(style: .large)
    private let statusLabel = UILabel()
    private let retryButton = UIButton(type: .system)

    private var items: [ModernAPIService.ShortieItem] = []
    private var seenVkeys = Set<String>()
    private var hiddenVkeys = Set<String>()
    private var currentIndex: Int = 0
    private var isFetchingBatch = false
    private var duplicateBatchStreak = 0
    private var lastKnownBoundsSize: CGSize = .zero

    private let player = AVPlayer()
    private var activeVkey: String?
    private var activeAttempts: [URL] = []
    private var activeAttemptIndex: Int = 0
    private var isManuallyPaused = false
    private var isMuted: Bool = AppSettings.shared.startVideosMuted
    private var wasPlayingBeforeScrub = false
    private var attemptWatchdog: DispatchWorkItem?

    // Vitesse
    private var baseRate: Float = AppSettings.shared.rememberShortiesRate ? AppSettings.shared.shortiesRate : 1.0
    private var boostActive = false
    private var boostRate: Float = 2.0
    private var boostStartY: CGFloat = 0
    private var boostLockedThisGesture = false
    private var holdingLocked = false
    private var unlockedThisGesture = false
    private var effectiveRate: Float { boostActive ? boostRate : baseRate }
    /// Vitesse ≥ 2× (bloquée par le geste ou choisie dans le menu) : maintenir ne change rien.
    private var isFastLocked: Bool { baseRate >= 1.999 }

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
        setupGestures()
        setupTopOverlay()
        setupCameraHUD()
        setupStatusOverlay()
        setupObservers()
        HLSCacheProxy.shared.start()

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
        endBoostIfNeeded()
        PlaybackActivity.shared.end(self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        cameraHUD.didAppear()
        PlaybackActivity.shared.begin(self)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Quitter les Shorties (autre onglet…) arrête automatiquement la caméra.
        cameraHUD.didDisappear()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        cameraHUD.hostDidLayout()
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
        // V40 : la vidéo s'arrête au-dessus de la barre d'onglets → le bas n'est plus masqué.
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    private func setupGestures() {
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(onDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        collectionView.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(onSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        singleTap.delegate = self
        collectionView.addGestureRecognizer(singleTap)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(onLongPress(_:)))
        longPress.minimumPressDuration = 0.3
        longPress.allowableMovement = 8
        longPress.delegate = self
        collectionView.addGestureRecognizer(longPress)

        // V41 : glisser vers la gauche → profil du créateur (TikTok)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(onHorizontalPan(_:)))
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        collectionView.addGestureRecognizer(pan)
        horizontalPan = pan
    }

    private weak var horizontalPan: UIPanGestureRecognizer?
    private var didTriggerHorizontalPan = false

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, pan === horizontalPan else { return true }
        guard !boostActive, !holdingLocked else { return false }
        let v = pan.velocity(in: view)
        return v.x < -120 && abs(v.x) > abs(v.y) * 1.8
    }

    @objc private func onHorizontalPan(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            didTriggerHorizontalPan = false
        case .changed:
            guard !didTriggerHorizontalPan else { return }
            if g.translation(in: view).x < -60 {
                didTriggerHorizontalPan = true
                guard currentIndex < items.count else { return }
                openCreatorProfile(for: items[currentIndex])
            }
        default:
            break
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var v: UIView? = touch.view
        while let current = v, current !== collectionView {
            if current is UIControl || current is CameraHUDTouchBlocking { return false }
            v = current.superview
        }
        return true
    }

    // MARK: - V42 Filmer pendant la lecture

    private func setupCameraHUD() {
        let btn = cameraHUD.recordButton
        headerStack.insertArrangedSubview(btn, at: 2)
        cameraHUD.install(in: view, presenter: self,
                          indicatorTop: headerStack.bottomAnchor, constant: 54,
                          previewTopInset: 64, previewBottomInset: 170)
        cameraHUD.onMessage = { [weak self] msg in
            guard let self = self else { return }
            if msg.contains("Réglages") {
                let alert = UIAlertController(title: "Caméra", message: msg, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "Ouvrir Réglages", style: .default) { _ in
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                })
                alert.addAction(UIAlertAction(title: "OK", style: .cancel))
                if self.presentedViewController == nil { self.present(alert, animated: true) }
            } else {
                self.showToast(msg)
            }
        }
        cameraHUD.sourceProvider = { [weak self] in
            guard let self = self, self.currentIndex < self.items.count else { return (id: nil, title: nil, video: nil) }
            let item = self.items[self.currentIndex]
            return (id: item.vkey, title: item.title, video: item.asVideo)
        }
        cameraHUD.playerProvider = { [weak self] in self?.player }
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
        view.addSubview(speedPill)
        speedPill.onTapWhenLocked = { [weak self] in
            self?.unlockSpeed()
        }
        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            headerStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            headerStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            speedPill.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 12),
            speedPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            speedPill.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -32)
        ])
        if abs(baseRate - 1.0) > 0.001 {
            speedPill.show(rate: baseRate, locked: true, hintSwipe: false)
            speedPill.compact(rate: baseRate)
        }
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
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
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
        attemptWatchdog?.cancel()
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
                    for it in batch where !self.hiddenVkeys.contains(it.vkey) && self.seenVkeys.insert(it.vkey).inserted {
                        newItems.append(it)
                    }

                    if !newItems.isEmpty {
                        self.duplicateBatchStreak = 0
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
                            self.warmUpUpcoming()
                        }
                        if self.items.count < 8 {
                            self.fetchBatch(reset: false)
                        }
                    } else if self.items.isEmpty {
                        self.statusLabel.text = "Aucun Shortie disponible pour le moment."
                        self.statusLabel.isHidden = false
                        self.retryButton.isHidden = false
                    } else if self.currentIndex >= self.items.count - 3, self.duplicateBatchStreak < 3 {
                        self.duplicateBatchStreak += 1
                        self.fetchBatch(reset: false)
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

    // MARK: - Stream selection

    private func orderedStreams(for item: ModernAPIService.ShortieItem) -> [URL] {
        let s = AppSettings.shared
        let target = s.lowBandwidthMode ? 480 : s.shortiesQuality
        return StreamQualityHint.reorder(item.streamURLs, target: target)
    }

    private func attempts(for item: ModernAPIService.ShortieItem) -> [URL] {
        var out: [URL] = []
        for u in orderedStreams(for: item) {
            if let p = HLSCacheProxy.shared.proxiedURL(for: u) { out.append(p) }
            out.append(u)
        }
        return out
    }

    private func warmUpUpcoming() {
        guard HLSCacheProxy.shared.isEnabled else { return }
        for offset in 1...2 {
            let idx = currentIndex + offset
            guard idx < items.count, let first = orderedStreams(for: items[idx]).first else { continue }
            HLSCacheProxy.shared.warmUp(first)
        }
    }

    // MARK: - Playback Coordination

    private func visibleActiveCell() -> ShortiePageCell? {
        collectionView.cellForItem(at: IndexPath(item: currentIndex, section: 0)) as? ShortiePageCell
    }

    private func canAutoPlay() -> Bool {
        viewIfLoaded?.window != nil && !isManuallyPaused && !(presentedViewController is UIAlertController)
            && (presentedViewController == nil || presentedViewController is PlaybackSpeedSheetViewController)
    }

    private func resumePlayback() {
        applyRateToItem()
        player.rate = effectiveRate
    }

    private func applyRateToItem() {
        if #available(iOS 16.0, *) {
            player.defaultRate = effectiveRate
        }
        player.currentItem?.audioTimePitchAlgorithm = .spectral
    }

    private func applyEffectiveRateNow() {
        applyRateToItem()
        if player.timeControlStatus != .paused {
            player.rate = effectiveRate
        }
        visibleActiveCell()?.setRateBadge(baseRate)
    }

    private func attachAndPlayCurrentCell() {
        guard viewIfLoaded?.window != nil else { return }
        guard presentedViewController == nil || presentedViewController is PlaybackSpeedSheetViewController else { return }
        guard currentIndex >= 0, currentIndex < items.count else { return }
        let item = items[currentIndex]

        for visible in collectionView.visibleCells {
            if let sc = visible as? ShortiePageCell,
               collectionView.indexPath(for: sc)?.item != currentIndex {
                sc.videoSurface.playerLayer.player = nil
                sc.posterView.alpha = 1
                sc.setPausedIndicator(false)
                sc.setBuffering(false)
            }
        }

        guard let cell = visibleActiveCell() else {
            DispatchQueue.main.async { [weak self] in
                self?.attachAndPlayCurrentCell()
            }
            return
        }

        if !CameraRecorder.shared.overridesAudioSession {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
        }

        cell.videoSurface.playerLayer.player = player
        cell.setRateBadge(baseRate)
        player.isMuted = isMuted

        if activeVkey == item.vkey, player.currentItem != nil {
            if !isManuallyPaused {
                resumePlayback()
                cell.setPausedIndicator(false)
            }
            return
        }

        activeVkey = item.vkey
        activeAttempts = attempts(for: item)
        isManuallyPaused = false
        cell.setPausedIndicator(false)
        cell.setProgress(0)
        startAttempt(at: 0, for: item)

        warmUpUpcoming()
        if currentIndex >= items.count - 3 {
            fetchBatch(reset: false)
        }
    }

    private func startAttempt(at idx: Int, for item: ModernAPIService.ShortieItem) {
        guard idx < activeAttempts.count else {
            visibleActiveCell()?.setBuffering(false)
            return
        }
        activeAttemptIndex = idx
        let streamURL = activeAttempts[idx]

        statusObservation?.invalidate()
        timeControlObservation?.invalidate()
        attemptWatchdog?.cancel()

        let playerItem = NativeMediaResourceLoader.directPlayerItem(
            for: streamURL,
            referer: "https://fr.pornhub.com/shorties"
        )
        let usesProxy = streamURL.host == "127.0.0.1"
        playerItem.preferredForwardBufferDuration = usesProxy ? 0 : (HLSCacheProxy.shared.isEnabled ? 60 : 8)
        playerItem.audioTimePitchAlgorithm = .spectral

        let vkey = item.vkey
        statusObservation = playerItem.observe(\.status, options: [.new]) { [weak self] observed, _ in
            DispatchQueue.main.async {
                guard let self = self, self.activeVkey == vkey else { return }
                if observed.status == .failed {
                    self.startAttempt(at: self.activeAttemptIndex + 1, for: item)
                } else if observed.status == .readyToPlay {
                    self.attemptWatchdog?.cancel()
                }
            }
        }

        stallDetector.reset()
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            DispatchQueue.main.async {
                guard let self = self, self.activeVkey == vkey else { return }
                self.stallDetector.update(p.timeControlStatus)
                guard let activeCell = self.visibleActiveCell() else { return }
                switch p.timeControlStatus {
                case .playing:
                    activeCell.setBuffering(false)
                    UIView.animate(withDuration: 0.22) { activeCell.posterView.alpha = 0 }
                case .waitingToPlayAtSpecifiedRate:
                    activeCell.setBuffering(true)
                default:
                    activeCell.setBuffering(false)
                }
            }
        }

        let watchdog = DispatchWorkItem { [weak self] in
            guard let self = self, self.activeVkey == vkey,
                  self.player.currentItem?.status == .unknown,
                  self.activeAttemptIndex + 1 < self.activeAttempts.count else { return }
            self.startAttempt(at: self.activeAttemptIndex + 1, for: item)
        }
        attemptWatchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + (usesProxy ? 8 : 12), execute: watchdog)

        player.replaceCurrentItem(with: playerItem)
        cameraHUD.sourceDidChange()
        visibleActiveCell()?.setBuffering(true)
        if canAutoPlay() {
            resumePlayback()
        }
    }

    // MARK: - Gestures

    @objc private func onSingleTap(_ g: UITapGestureRecognizer) {
        togglePlayPause()
    }

    @objc private func onDoubleTap(_ g: UITapGestureRecognizer) {
        guard currentIndex < items.count, let cell = visibleActiveCell() else { return }
        let item = items[currentIndex]
        cell.showHeartBurst(at: g.location(in: cell.contentView))
        if !UserBookmarks.shared.checkVideoBookmarksContain(item.asVideo) {
            toggleFavorite(for: item, in: cell)
        } else {
            ThemeManager.shared.haptic(.light)
        }
    }

    @objc private func onLongPress(_ g: UILongPressGestureRecognizer) {
        let loc = g.location(in: view)
        switch g.state {
        case .began:
            let fraction = loc.x / max(1, view.bounds.width)
            if fraction < 0.33 || fraction > 0.67 {
                if isFastLocked {
                    beginLockedHold(at: loc)
                } else {
                    beginBoost(at: loc)
                }
            } else {
                ThemeManager.shared.haptic(.medium)
                presentSpeedMenu()
            }
        case .changed:
            let dy = loc.y - boostStartY
            if boostActive, !boostLockedThisGesture, dy > 70 {
                lockBoost()
            } else if holdingLocked, !unlockedThisGesture, dy > 70 {
                unlockFromHold()
            }
        case .ended, .cancelled, .failed:
            endBoostIfNeeded()
            endLockedHold()
        default:
            break
        }
    }

    private func beginBoost(at loc: CGPoint) {
        guard currentIndex < items.count else { return }
        boostActive = true
        boostLockedThisGesture = false
        boostStartY = loc.y
        boostRate = 2.0
        collectionView.isScrollEnabled = false
        ThemeManager.shared.haptic(.medium)
        if isManuallyPaused {
            isManuallyPaused = false
            visibleActiveCell()?.setPausedIndicator(false)
        }
        applyRateToItem()
        player.rate = effectiveRate
        speedPill.showText("2× · glisse ↓ pour bloquer", symbol: "forward.fill", locked: false)
    }

    private func lockBoost() {
        boostLockedThisGesture = true
        baseRate = boostRate
        if AppSettings.shared.rememberShortiesRate {
            AppSettings.shared.shortiesRate = baseRate
        }
        ThemeManager.shared.notificationHaptic(.success)
        speedPill.showText("2× bloqué · rappuie + glisse ↓ pour 1×", symbol: nil, locked: true)
        visibleActiveCell()?.setRateBadge(baseRate)
    }

    private func endBoostIfNeeded() {
        guard boostActive else { return }
        boostActive = false
        collectionView.isScrollEnabled = true
        applyEffectiveRateNow()
        if boostLockedThisGesture || abs(baseRate - 1.0) > 0.001 {
            if boostLockedThisGesture {
                speedPill.showText("\(PlaybackSpeedSheetViewController.badge(baseRate)) bloqué · rappuie + glisse ↓ pour 1×", symbol: nil, locked: true)
            } else {
                speedPill.show(rate: baseRate, locked: true, hintSwipe: false)
            }
            scheduleCompactPill()
        } else {
            speedPill.hide()
        }
        boostLockedThisGesture = false
    }

    /// Déjà en 2× (ou plus) : maintenir ne change rien, seul « glisser ↓ » ramène à 1×.
    private func beginLockedHold(at loc: CGPoint) {
        holdingLocked = true
        unlockedThisGesture = false
        boostStartY = loc.y
        collectionView.isScrollEnabled = false
        ThemeManager.shared.haptic(.light)
        speedPill.showText("\(PlaybackSpeedSheetViewController.badge(baseRate)) bloqué · glisse ↓ pour revenir à 1×", symbol: "chevron.down", locked: true)
    }

    private func unlockFromHold() {
        unlockedThisGesture = true
        ThemeManager.shared.notificationHaptic(.success)
        baseRate = 1.0
        if AppSettings.shared.rememberShortiesRate {
            AppSettings.shared.shortiesRate = 1.0
        }
        applyEffectiveRateNow()
        speedPill.showText("1× · vitesse normale", symbol: "play.fill", locked: false)
    }

    private func endLockedHold() {
        guard holdingLocked else { return }
        holdingLocked = false
        collectionView.isScrollEnabled = true
        if unlockedThisGesture {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                guard let self = self, !self.boostActive, !self.holdingLocked, abs(self.baseRate - 1.0) < 0.001 else { return }
                self.speedPill.hide()
            }
        } else {
            speedPill.show(rate: baseRate, locked: true, hintSwipe: false)
            scheduleCompactPill()
        }
        unlockedThisGesture = false
    }

    private func scheduleCompactPill() {
        let r = baseRate
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self = self, !self.boostActive, abs(self.baseRate - r) < 0.001 else { return }
            self.speedPill.compact(rate: r)
        }
    }

    private func unlockSpeed() {
        ThemeManager.shared.haptic(.light)
        setBaseRate(1.0)
    }

    private func setBaseRate(_ r: Float) {
        baseRate = r
        if AppSettings.shared.rememberShortiesRate {
            AppSettings.shared.shortiesRate = r
        }
        applyEffectiveRateNow()
        if abs(r - 1.0) > 0.001 {
            speedPill.show(rate: r, locked: true, hintSwipe: false)
            scheduleCompactPill()
        } else {
            speedPill.hide()
        }
    }

    // MARK: - Menu vitesse & options

    private func presentSpeedMenu() {
        guard currentIndex < items.count, presentedViewController == nil else { return }
        let item = items[currentIndex]
        let s = AppSettings.shared
        let sheet = PlaybackSpeedSheetViewController()
        sheet.currentRate = baseRate
        sheet.onRateChange = { [weak self] r in
            self?.setBaseRate(r)
        }
        sheet.onDismiss = { [weak self] in
            self?.attachAndPlayCurrentCell()
        }

        let qualityLabel: String = {
            if s.lowBandwidthMode { return "Qualité : 480p (connexion faible)" }
            return s.shortiesQuality == 0 ? "Qualité : Auto" : "Qualité : \(s.shortiesQuality)p"
        }()

        sheet.options = [
            .init(title: "Garder cette vitesse pour tous les Shorties", symbol: "pin.fill", toggleState: s.rememberShortiesRate) { [weak self] on in
                AppSettings.shared.rememberShortiesRate = on
                if on, let self = self { AppSettings.shared.shortiesRate = self.baseRate }
            },
            .init(title: "Passer automatiquement au suivant", symbol: "arrow.down.to.line", toggleState: s.shortiesAutoAdvance) { on in
                AppSettings.shared.shortiesAutoAdvance = on
            },
            .init(title: "Remplir l'écran", symbol: "arrow.up.left.and.arrow.down.right", toggleState: s.shortiesFillScreen) { [weak self] on in
                AppSettings.shared.shortiesFillScreen = on
                self?.applyFillToVisibleCells()
            },
            .init(title: "Son coupé", symbol: "speaker.slash.fill", toggleState: isMuted) { [weak self] on in
                self?.setMuted(on)
            },
            .init(title: qualityLabel, symbol: "dial.medium.fill") { [weak self] _ in
                self?.presentQualityPicker()
            },
            .init(title: offlineMenuTitle(for: item), symbol: "arrow.down.circle.fill") { [weak self] _ in
                self?.downloadOffline(item)
            },
            cameraSheetOption(),
            .init(title: "Ouvrir la fiche de la vidéo", symbol: "rectangle.portrait.and.arrow.right") { [weak self] _ in
                self?.openFullVideoSheet(for: item)
            },
            .init(title: "Profil de @\(item.creatorName)", symbol: "person.crop.circle") { [weak self] _ in
                self?.openCreatorProfile(for: item)
            },
            .init(title: "Copier le lien", symbol: "link") { [weak self] _ in
                UIPasteboard.general.string = "https://fr.pornhub.com/view_video.php?viewkey=\(item.vkey)"
                ThemeManager.shared.notificationHaptic(.success)
                self?.showToast("Lien copié")
            },
            .init(title: "Partager…", symbol: "square.and.arrow.up") { [weak self] _ in
                self?.share(item)
            },
            .init(title: "Pas intéressé", symbol: "hand.thumbsdown.fill", destructive: true) { [weak self] _ in
                self?.markNotInterested(item)
            }
        ]
        present(sheet, animated: true)
    }

    private func cameraSheetOption() -> PlaybackSpeedSheetViewController.Option {
        if CameraRecorder.shared.isActive {
            return PlaybackSpeedSheetViewController.Option(title: "Arrêter l'enregistrement caméra", symbol: "stop.circle.fill", destructive: true) { [weak self] _ in
                self?.cameraHUD.stop()
            }
        }
        let m = AppSettings.shared.cameraDefaultMode
        return PlaybackSpeedSheetViewController.Option(title: "Filmer : \(m.title.lowercased())", symbol: "video.fill") { [weak self] _ in
            self?.cameraHUD.start(mode: m)
        }
    }

    // MARK: - V41 Hors ligne

    private func offlineMenuTitle(for item: ModernAPIService.ShortieItem) -> String {
        let mgr = OfflineDownloadManager.shared
        if mgr.isDownloaded(item.vkey) { return "Disponible hors ligne ✓" }
        if let e = mgr.entry(for: item.vkey), e.isActive { return "Téléchargement… \(OfflineFormat.percent(e.progress))" }
        return "Télécharger hors ligne (\(AppSettings.shared.offlineQuality)p)"
    }

    private func downloadOffline(_ item: ModernAPIService.ShortieItem) {
        let mgr = OfflineDownloadManager.shared
        if mgr.isDownloaded(item.vkey) {
            showToast("Déjà disponible dans Compte › Vidéos hors ligne")
            return
        }
        let go = { [weak self] in
            let r = mgr.download(video: item.asVideo, streamURLs: item.streamURLs)
            ThemeManager.shared.notificationHaptic(.success)
            switch r {
            case .started: self?.showToast("Téléchargement lancé · Compte › Vidéos hors ligne")
            case .alreadyRunning: self?.showToast("Téléchargement déjà en cours")
            case .alreadyDownloaded: self?.showToast("Déjà disponible hors ligne")
            }
        }
        if AppSettings.shared.warnCellularDownloads && NetworkStatus.shared.isCellular {
            let alert = UIAlertController(title: "Données mobiles",
                                          message: "Vous n'êtes pas en Wi-Fi. Télécharger quand même ?",
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
            alert.addAction(UIAlertAction(title: "Télécharger", style: .default) { _ in go() })
            present(alert, animated: true)
        } else {
            go()
        }
    }

    private func presentQualityPicker() {
        guard currentIndex < items.count else { return }
        let item = items[currentIndex]
        let available = Set(item.streamURLs.map { StreamQualityHint.height(from: $0) }.filter { $0 > 0 })
        let alert = UIAlertController(title: "Qualité des Shorties", message: AppSettings.shared.lowBandwidthMode ? "Le mode connexion faible (Paramètres) force 480p." : nil, preferredStyle: .actionSheet)
        let current = AppSettings.shared.shortiesQuality
        alert.addAction(UIAlertAction(title: "Auto" + (current == 0 ? " ✓" : ""), style: .default) { [weak self] _ in
            self?.changeQuality(0)
        })
        for h in [1080, 720, 480, 240] where available.isEmpty || available.contains(h) {
            alert.addAction(UIAlertAction(title: "\(h)p" + (current == h ? " ✓" : ""), style: .default) { [weak self] _ in
                self?.changeQuality(h)
            })
        }
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel) { [weak self] _ in
            self?.attachAndPlayCurrentCell()
        })
        if let pop = alert.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        present(alert, animated: true)
    }

    private func changeQuality(_ h: Int) {
        AppSettings.shared.shortiesQuality = h
        guard currentIndex < items.count else { return }
        let item = items[currentIndex]
        let resumeAt = player.currentTime()
        activeAttempts = attempts(for: item)
        startAttempt(at: 0, for: item)
        if resumeAt.isNumeric, resumeAt.seconds > 0.5 {
            player.seek(to: resumeAt, toleranceBefore: .zero, toleranceAfter: .positiveInfinity)
        }
        attachAndPlayCurrentCell()
    }

    private func applyFillToVisibleCells() {
        let fill = AppSettings.shared.shortiesFillScreen
        for c in collectionView.visibleCells {
            (c as? ShortiePageCell)?.setFillScreen(fill)
        }
    }

    private func share(_ item: ModernAPIService.ShortieItem) {
        guard let url = URL(string: "https://fr.pornhub.com/view_video.php?viewkey=\(item.vkey)") else { return }
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let pop = vc.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 80, width: 1, height: 1)
        }
        vc.completionWithItemsHandler = { [weak self] _, _, _, _ in
            self?.attachAndPlayCurrentCell()
        }
        present(vc, animated: true)
    }

    private func markNotInterested(_ item: ModernAPIService.ShortieItem) {
        hiddenVkeys.insert(item.vkey)
        guard let idx = items.firstIndex(of: item) else { return }
        player.pause()
        activeVkey = nil
        items.remove(at: idx)
        collectionView.performBatchUpdates({
            self.collectionView.deleteItems(at: [IndexPath(item: idx, section: 0)])
        }, completion: { [weak self] _ in
            guard let self = self else { return }
            self.currentIndex = min(self.currentIndex, max(0, self.items.count - 1))
            self.attachAndPlayCurrentCell()
        })
        showToast("D'accord, on vous en montrera moins.")
        if items.count - currentIndex < 4 { fetchBatch(reset: false) }
    }

    private func showToast(_ text: String) {
        let label = PaddingToastLabel()
        label.text = text
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textColor = .white
        label.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        label.layer.cornerRadius = 16
        label.clipsToBounds = true
        label.alpha = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -110)
        ])
        UIView.animate(withDuration: 0.2) { label.alpha = 1 } completion: { _ in
            UIView.animate(withDuration: 0.3, delay: 1.6, options: []) { label.alpha = 0 } completion: { _ in
                label.removeFromSuperview()
            }
        }
    }

    // MARK: - Actions

    private func togglePlayPause() {
        ThemeManager.shared.haptic(.light)
        guard let cell = visibleActiveCell() else { return }
        if player.timeControlStatus != .paused {
            isManuallyPaused = true
            player.pause()
            cell.setPausedIndicator(true)
        } else {
            isManuallyPaused = false
            resumePlayback()
            cell.setPausedIndicator(false)
        }
    }

    private func setMuted(_ muted: Bool) {
        isMuted = muted
        player.isMuted = muted
        var cfg = muteButton.configuration
        cfg?.image = UIImage(
            systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)
        )
        muteButton.configuration = cfg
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

    // Scrubbing
    private func scrubBegan() {
        wasPlayingBeforeScrub = player.timeControlStatus != .paused
        player.pause()
    }

    private func scrubChanged(_ value: Float) {
        guard let duration = player.currentItem?.duration, duration.isNumeric, duration.seconds > 0 else { return }
        let target = Double(value) * duration.seconds
        visibleActiveCell()?.setScrubTime(current: target, total: duration.seconds)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 0.5, preferredTimescale: 600))
    }

    private func scrubEnded(_ value: Float) {
        scrubChanged(value)
        if wasPlayingBeforeScrub || !isManuallyPaused {
            isManuallyPaused = false
            visibleActiveCell()?.setPausedIndicator(false)
            resumePlayback()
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
        setMuted(!isMuted)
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
        if AppSettings.shared.shortiesAutoAdvance, currentIndex + 1 < items.count, !boostActive {
            let next = currentIndex + 1
            collectionView.scrollToItem(at: IndexPath(item: next, section: 0), at: .top, animated: true)
            return
        }
        player.seek(to: .zero)
        if canAutoPlay() {
            resumePlayback()
        }
    }

    @objc private func onAppLocked() {
        player.pause()
        endBoostIfNeeded()
        endLockedHold()
    }

    @objc private func onSettingsChanged() {
        quickLockButton.isHidden = !AppSettings.shared.hasPasscode
    }
}

private final class PaddingToastLabel: UILabel {
    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: UIEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)))
    }

    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize
        return CGSize(width: s.width + 32, height: s.height + 16)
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
        cell.configure(with: item, isFavorited: isFav, fillScreen: AppSettings.shared.shortiesFillScreen)
        cell.setRateBadge(baseRate)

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
        cell.onMore = { [weak self] in
            ThemeManager.shared.haptic()
            self?.presentSpeedMenu()
        }
        cell.onScrubBegan = { [weak self] in self?.scrubBegan() }
        cell.onScrubChanged = { [weak self] v in self?.scrubChanged(v) }
        cell.onScrubEnded = { [weak self] v in self?.scrubEnded(v) }
        return cell
    }

    func collectionView(_ cv: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths where ip.item < items.count {
            if let pStr = items[ip.item].posterURL, let pURL = URL(string: pStr) {
                NativeImageLoader.shared.prefetch(with: pURL)
            }
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        endBoostIfNeeded()
        endLockedHold()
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
        guard !items.isEmpty else { return }
        let pageHeight = max(1, collectionView.bounds.height)
        let newIndex = max(0, min(items.count - 1, Int(round(collectionView.contentOffset.y / pageHeight))))
        if newIndex != currentIndex {
            currentIndex = newIndex
            isManuallyPaused = false
        }
        attachAndPlayCurrentCell()
    }
}
