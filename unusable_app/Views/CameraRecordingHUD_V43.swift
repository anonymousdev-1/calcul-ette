//
//  CameraRecordingHUD_V43.swift
//  unusable_app
//
//  V43 (bêta) : aperçu qui reste droit (suit l'orientation de l'écran, format paysage
//  quand l'écran est en paysage), signalement des vidéos lues (liste « vidéo d'origine »),
//  lecteur fourni pour l'incrustation, calque passe-plat `CameraOverlayContainerView`
//  qui garde le bouton caméra au-dessus des commandes du lecteur.
//
//  V42 (bêta) : interface « Filmer pendant la lecture ».
//    - bouton caméra (menu : avant / arrière / les deux, micro, aperçu) ;
//    - pastille REC rouge toujours visible pendant l'enregistrement (chrono + ■ stop) ;
//    - petit aperçu façon FaceTime : déplaçable (s'aimante aux coins), toucher = agrandir,
//      toucher la vignette = inverser les caméras, bouton œil = masquer/afficher.
//  SÉCURITÉ : la caméra ne s'allume JAMAIS toute seule — uniquement après un appui
//  explicite sur « Filmer » (avant ou pendant la vidéo). Aucune autorisation demandée
//  avant ce premier appui.
//

import AVFoundation
import UIKit

/// Les vues du HUD ne doivent pas déclencher les gestes du lecteur (appui long, double-tap…).
protocol CameraHUDTouchBlocking: AnyObject {}

final class CameraRecordingHUD: NSObject, CameraRecorderHost {
    enum ButtonStyle { case floating, pill }

    let recordButton = UIButton(type: .system)
    private let style: ButtonStyle
    private let indicator = RecordingIndicatorView()
    private let previewBox = CameraPreviewBox()
    private weak var hostView: UIView?
    private weak var presenter: UIViewController?
    private var timer: Timer?

    /// Vidéo en cours (métadonnées de l'enregistrement).
    var sourceProvider: (() -> (id: String?, title: String?, video: Video?))?
    /// Message court (toast) ; par défaut une alerte.
    var onMessage: ((String) -> Void)?
    /// V43 : lecteur affiché (images incrustées dans l'enregistrement si l'option est active).
    var playerProvider: (() -> AVPlayer?)?
    /// V43.1 : le bouton ouvre une feuille d'actions présentée explicitement par l'écran hôte
    /// (au lieu d'un menu contextuel). Indispensable quand le bouton est dans un calque
    /// placé au-dessus du lecteur : iOS ne sait pas d'où présenter un menu contextuel
    /// hors de la hiérarchie du lecteur, et l'appui ne faisait alors plus rien.
    var usesActionSheet = false {
        didSet { updateRecordButton() }
    }
    private var lastInterfaceOrientation: UIInterfaceOrientation = .unknown

    init(style: ButtonStyle) {
        self.style = style
        super.init()
        recordButton.addTarget(self, action: #selector(onRecordButtonTap), for: .touchUpInside)
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(refresh), name: .cameraRecorderStateChanged, object: nil)
        nc.addObserver(self, selector: #selector(refresh), name: .didUpdateAppSettings, object: nil)
        updateRecordButton()
    }

    deinit {
        timer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    /// Installe la pastille REC et l'aperçu dans la vue hôte.
    func install(in host: UIView, presenter: UIViewController,
                 indicatorTop: NSLayoutYAxisAnchor, constant: CGFloat,
                 previewTopInset: CGFloat, previewBottomInset: CGFloat) {
        hostView = host
        self.presenter = presenter
        previewBox.topInset = previewTopInset
        previewBox.bottomInset = previewBottomInset
        previewBox.isHidden = true
        host.addSubview(previewBox)

        indicator.translatesAutoresizingMaskIntoConstraints = false
        indicator.isHidden = true
        host.addSubview(indicator)
        NSLayoutConstraint.activate([
            indicator.topAnchor.constraint(equalTo: indicatorTop, constant: constant),
            indicator.leadingAnchor.constraint(equalTo: host.safeAreaLayoutGuide.leadingAnchor, constant: 14)
        ])
        indicator.onStop = { [weak self] in self?.stop() }
        indicator.onTogglePreview = {
            ThemeManager.shared.selectionHaptic()
            CameraRecorder.shared.previewHiddenByUser.toggle()
        }
        refresh()
    }

    func hostDidLayout() {
        updateOrientation()
        previewBox.snap(animated: false)
    }

    private func updateOrientation() {
        guard let io = hostView?.window?.windowScene?.interfaceOrientation, io != .unknown else { return }
        guard io != lastInterfaceOrientation else { return }
        lastInterfaceOrientation = io
        previewBox.isLandscape = io.isLandscape
        if CameraRecorder.shared.isTopHost(self) || !CameraRecorder.shared.isActive {
            CameraRecorder.shared.setPreviewOrientation(io)
        }
    }

    func didAppear() {
        CameraRecorder.shared.hostDidAppear(self)
        lastInterfaceOrientation = .unknown
        updateOrientation()
        sourceDidChange()
        refresh()
    }

    /// V43 : à appeler quand la vidéo affichée change (Shortie suivant, nouveau lecteur…).
    func sourceDidChange() {
        let rec = CameraRecorder.shared
        guard rec.isActive, rec.isTopHost(self) else { return }
        let src = sourceProvider?() ?? (id: nil, title: nil, video: nil)
        rec.noteSource(id: src.id, title: src.title, video: src.video)
        rec.followPlayback(playerProvider?())
    }

    func cameraRecorderDidBecomeTop() {
        lastInterfaceOrientation = .unknown
        updateOrientation()
        sourceDidChange()
    }

    func didDisappear() {
        CameraRecorder.shared.hostDidDisappear(self)
        refresh()
    }

    var isRecording: Bool { CameraRecorder.shared.isActive }

    // MARK: Actions

    /// Appelé UNIQUEMENT suite à un appui de l'utilisateur.
    func start(mode: CameraCaptureMode) {
        guard !CameraRecorder.shared.isActive else { return }
        ThemeManager.shared.haptic(.medium)
        let src = sourceProvider?() ?? (id: nil, title: nil, video: nil)
        updateOrientation()
        if let io = hostView?.window?.windowScene?.interfaceOrientation { CameraRecorder.shared.setPreviewOrientation(io) }
        CameraRecorder.shared.start(mode: mode, sourceID: src.id, sourceTitle: src.title, sourceVideo: src.video,
                                    player: playerProvider?()) { [weak self] err in
            guard let err = err else { return }
            self?.show(err)
        }
    }

    func stop() {
        ThemeManager.shared.haptic(.medium)
        CameraRecorder.shared.stop()
    }

    @objc private func onRecordButtonTap() {
        let rec = CameraRecorder.shared
        switch rec.state {
        case .recording:
            stop()
        case .idle:
            if usesActionSheet { presentModeSheet() }
        default:
            break
        }
    }

    /// Présentateur réellement disponible (le lecteur, ou ce qu'il affiche déjà par-dessus).
    private func topPresenter() -> UIViewController? {
        guard var p = presenter else { return nil }
        while let next = p.presentedViewController, !next.isBeingDismissed { p = next }
        return p
    }

    /// Feuille « Filmer pendant la lecture ». La caméra ne s'allume qu'après le choix d'un mode.
    func presentModeSheet() {
        guard let p = topPresenter(), !(p is UIAlertController) else { return }
        ThemeManager.shared.selectionHaptic()
        let s = AppSettings.shared
        let sheet = UIAlertController(title: "Filmer pendant la lecture",
                                      message: "La caméra s'allume seulement après ton choix.",
                                      preferredStyle: .actionSheet)
        let def = s.cameraDefaultMode
        let modes = [def] + CameraCaptureMode.allCases.filter { $0 != def }
        for m in modes {
            let unsupported = m == .both && !CameraCaptureMode.isMultiCamSupported
            var title = m.title
            if unsupported { title += " (non pris en charge)" } else if m == def { title += " · par défaut" }
            let a = UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.start(mode: m)
            }
            a.isEnabled = !unsupported
            a.setValue(UIImage(systemName: m.symbol), forKey: "image")
            sheet.addAction(a)
        }
        let mic = UIAlertAction(title: s.cameraRecordAudio ? "Son du micro : activé" : "Son du micro : coupé",
                                style: .default) { [weak self] _ in
            AppSettings.shared.cameraRecordAudio.toggle()
            self?.reopenSheetSoon()
        }
        mic.setValue(UIImage(systemName: s.cameraRecordAudio ? "mic.fill" : "mic.slash.fill"), forKey: "image")
        sheet.addAction(mic)
        let preview = UIAlertAction(title: s.cameraShowPreview ? "Aperçu : affiché" : "Aperçu : masqué",
                                    style: .default) { [weak self] _ in
            AppSettings.shared.cameraShowPreview.toggle()
            self?.reopenSheetSoon()
        }
        preview.setValue(UIImage(systemName: "pip"), forKey: "image")
        sheet.addAction(preview)
        let composite = UIAlertAction(title: "Inclure la vidéo regardée : \(s.cameraCompositeMode.shortTitle)",
                                      style: .default) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self?.presentCompositeSheet() }
        }
        composite.setValue(UIImage(systemName: "rectangle.on.rectangle"), forKey: "image")
        sheet.addAction(composite)
        let library = UIAlertAction(title: "Mes enregistrements", style: .default) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self?.openLibrary() }
        }
        library.setValue(UIImage(systemName: "film.stack"), forKey: "image")
        sheet.addAction(library)
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        anchor(sheet)
        p.present(sheet, animated: true)
    }

    private func presentCompositeSheet() {
        guard let p = topPresenter(), !(p is UIAlertController) else { return }
        let current = AppSettings.shared.cameraCompositeMode
        let sheet = UIAlertController(title: "Inclure la vidéo regardée",
                                      message: "Ajoute l'image de la vidéo en cours dans l'enregistrement final.",
                                      preferredStyle: .actionSheet)
        for m in CameraCompositeMode.allCases {
            sheet.addAction(UIAlertAction(title: (m == current ? "✓ " : "") + m.title, style: .default) { [weak self] _ in
                AppSettings.shared.cameraCompositeMode = m
                self?.reopenSheetSoon()
            })
        }
        sheet.addAction(UIAlertAction(title: "Retour", style: .cancel) { [weak self] _ in self?.reopenSheetSoon() })
        anchor(sheet)
        p.present(sheet, animated: true)
    }

    private func reopenSheetSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self = self, CameraRecorder.shared.state == .idle else { return }
            self.presentModeSheet()
        }
    }

    private func anchor(_ sheet: UIAlertController) {
        guard let pop = sheet.popoverPresentationController else { return }
        if recordButton.window != nil {
            pop.sourceView = recordButton
            pop.sourceRect = recordButton.bounds
            pop.permittedArrowDirections = [.up, .down, .left, .right]
        } else if let v = presenter?.view {
            pop.sourceView = v
            pop.sourceRect = CGRect(x: v.bounds.midX, y: v.bounds.midY, width: 1, height: 1)
            pop.permittedArrowDirections = []
        }
    }

    private func show(_ message: String) {
        if let onMessage = onMessage {
            onMessage(message)
            return
        }
        guard let p = presenter, p.presentedViewController == nil else { return }
        let alert = UIAlertController(title: "Caméra", message: message, preferredStyle: .alert)
        if message.contains("Réglages") {
            alert.addAction(UIAlertAction(title: "Ouvrir Réglages", style: .default) { _ in
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            })
        }
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        p.present(alert, animated: true)
    }

    func openLibrary() {
        guard let p = presenter else { return }
        let nav = UINavigationController(rootViewController: CameraRecordingsViewController())
        nav.modalPresentationStyle = .pageSheet
        p.present(nav, animated: true)
    }

    // MARK: Menu

    /// Menu « Filmer pendant la lecture » (aussi utilisé par la fiche vidéo).
    static func modeActions(handler: @escaping (CameraCaptureMode) -> Void) -> [UIAction] {
        let def = AppSettings.shared.cameraDefaultMode
        let modes = [def] + CameraCaptureMode.allCases.filter { $0 != def }
        return modes.map { m in
            let a = UIAction(title: m.title, image: UIImage(systemName: m.symbol)) { _ in handler(m) }
            if m == .both && !CameraCaptureMode.isMultiCamSupported {
                a.attributes = .disabled
                a.subtitle = "Non pris en charge sur cet iPhone"
            } else if m == def {
                a.subtitle = "Par défaut"
            }
            return a
        }
    }

    func makeMenu() -> UIMenu {
        let s = AppSettings.shared
        let modes = CameraRecordingHUD.modeActions { [weak self] m in self?.start(mode: m) }
        let mic = UIAction(title: "Son du micro",
                           image: UIImage(systemName: s.cameraRecordAudio ? "mic.fill" : "mic.slash.fill"),
                           state: s.cameraRecordAudio ? .on : .off) { _ in
            AppSettings.shared.cameraRecordAudio.toggle()
        }
        let preview = UIAction(title: "Afficher l'aperçu",
                               image: UIImage(systemName: "pip"),
                               state: s.cameraShowPreview ? .on : .off) { _ in
            AppSettings.shared.cameraShowPreview.toggle()
        }
        let library = UIAction(title: "Mes enregistrements", image: UIImage(systemName: "film.stack")) { [weak self] _ in
            self?.openLibrary()
        }
        let compositeActions = CameraCompositeMode.allCases.map { m in
            UIAction(title: m.title, image: UIImage(systemName: m.symbol),
                     state: s.cameraCompositeMode == m ? .on : .off) { _ in
                AppSettings.shared.cameraCompositeMode = m
            }
        }
        let composite = UIMenu(title: "Inclure la vidéo regardée : \(s.cameraCompositeMode.shortTitle)",
                               image: UIImage(systemName: "rectangle.on.rectangle"),
                               children: compositeActions)
        return UIMenu(title: "Filmer pendant la lecture — la caméra s'allume seulement maintenant", children: [
            UIMenu(title: "", options: .displayInline, children: modes),
            UIMenu(title: "", options: .displayInline, children: [mic, preview, composite]),
            library
        ])
    }

    private func updateRecordButton() {
        let rec = CameraRecorder.shared
        let active = rec.isActive
        var cfg = UIButton.Configuration.filled()
        cfg.cornerStyle = .capsule
        cfg.buttonSize = .small
        let symbol = active ? "stop.fill" : "video.fill"
        cfg.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold))
        cfg.baseBackgroundColor = active ? .systemRed : UIColor.black.withAlphaComponent(style == .floating ? 0.55 : 0.45)
        cfg.baseForegroundColor = .white
        if rec.state == .starting || rec.state == .stopping { cfg.showsActivityIndicator = true }
        recordButton.configuration = cfg
        recordButton.isHidden = !AppSettings.shared.cameraShowButton && !active
        if usesActionSheet {
            recordButton.menu = nil
            recordButton.showsMenuAsPrimaryAction = false
        } else {
            recordButton.menu = active ? nil : makeMenu()
            recordButton.showsMenuAsPrimaryAction = !active
        }
        recordButton.accessibilityLabel = active ? "Arrêter l'enregistrement" : "Filmer pendant la lecture"
    }

    // MARK: État

    func cameraRecorderAdoptPreviews(_ layers: [AVCaptureDevice.Position: AVCaptureVideoPreviewLayer]) {
        previewBox.adopt(layers)
        refresh()
    }

    @objc private func refresh() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.refresh() }
            return
        }
        updateRecordButton()
        let rec = CameraRecorder.shared
        let showing = rec.state == .recording || rec.state == .stopping
        let isTop = rec.isTopHost(self)

        indicator.isHidden = !showing
        indicator.setStopping(rec.state == .stopping)
        indicator.setPreviewToggle(visible: !rec.previewLayers.isEmpty, hidden: rec.previewHiddenByUser)

        let wantPreview = showing && isTop && !rec.previewLayers.isEmpty && !rec.previewHiddenByUser
        if wantPreview && previewBox.isHidden {
            previewBox.isHidden = false
            previewBox.alpha = 0
            previewBox.snap(animated: false)
            UIView.animate(withDuration: 0.25) { self.previewBox.alpha = 1 }
        } else if !wantPreview && !previewBox.isHidden {
            previewBox.isHidden = true
        }

        if showing {
            if timer == nil {
                let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                    self?.indicator.setTime(CameraRecorder.shared.elapsed)
                }
                RunLoop.main.add(t, forMode: .common)
                timer = t
            }
            indicator.setTime(rec.elapsed)
        } else {
            timer?.invalidate()
            timer = nil
        }
        if let host = hostView {
            host.bringSubviewToFront(previewBox)
            host.bringSubviewToFront(indicator)
        }
    }
}

// MARK: - Pastille REC

final class RecordingIndicatorView: UIView, CameraHUDTouchBlocking {
    var onStop: (() -> Void)?
    var onTogglePreview: (() -> Void)?

    private let dot = UIView()
    private let timeLabel = UILabel()
    private let eyeButton = UIButton(type: .system)
    private let stopButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.black.withAlphaComponent(0.66)
        layer.cornerRadius = 18
        layer.cornerCurve = .continuous
        isAccessibilityElement = false

        dot.backgroundColor = .systemRed
        dot.layer.cornerRadius = 5
        dot.translatesAutoresizingMaskIntoConstraints = false

        timeLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .bold)
        timeLabel.textColor = .white
        timeLabel.text = "REC 0:00"

        var eye = UIButton.Configuration.plain()
        eye.baseForegroundColor = .white
        eye.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        eyeButton.configuration = eye
        eyeButton.accessibilityLabel = "Masquer ou afficher l'aperçu"
        eyeButton.addTarget(self, action: #selector(onEye), for: .touchUpInside)

        var stop = UIButton.Configuration.filled()
        stop.cornerStyle = .capsule
        stop.baseBackgroundColor = .systemRed
        stop.baseForegroundColor = .white
        stop.image = UIImage(systemName: "stop.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .black))
        stop.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8)
        stopButton.configuration = stop
        stopButton.accessibilityLabel = "Arrêter l'enregistrement"
        stopButton.addTarget(self, action: #selector(onStopTap), for: .touchUpInside)

        let dotWrap = UIView()
        dotWrap.translatesAutoresizingMaskIntoConstraints = false
        dotWrap.addSubview(dot)

        let stack = UIStackView(arrangedSubviews: [dotWrap, timeLabel, eyeButton, stopButton])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 36),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            dotWrap.widthAnchor.constraint(equalToConstant: 10),
            dotWrap.heightAnchor.constraint(equalToConstant: 10),
            dot.widthAnchor.constraint(equalToConstant: 10),
            dot.heightAnchor.constraint(equalToConstant: 10),
            dot.centerXAnchor.constraint(equalTo: dotWrap.centerXAnchor),
            dot.centerYAnchor.constraint(equalTo: dotWrap.centerYAnchor)
        ])
        startPulse()
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { startPulse() }
    }

    private func startPulse() {
        dot.layer.removeAnimation(forKey: "pulse")
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 1
        a.toValue = 0.25
        a.duration = 0.7
        a.autoreverses = true
        a.repeatCount = .infinity
        dot.layer.add(a, forKey: "pulse")
    }

    func setTime(_ t: TimeInterval) {
        timeLabel.text = "REC \(OfflineFormat.time(t))"
        accessibilityLabel = "Enregistrement en cours, \(OfflineFormat.time(t))"
    }

    func setStopping(_ stopping: Bool) {
        stopButton.isEnabled = !stopping
        alpha = stopping ? 0.6 : 1
        if stopping { timeLabel.text = "Sauvegarde…" }
    }

    func setPreviewToggle(visible: Bool, hidden: Bool) {
        eyeButton.isHidden = !visible
        var cfg = eyeButton.configuration
        cfg?.image = UIImage(systemName: hidden ? "eye.slash.fill" : "eye.fill",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        eyeButton.configuration = cfg
    }

    @objc private func onEye() { onTogglePreview?() }
    @objc private func onStopTap() { onStop?() }
}

// MARK: - Aperçu flottant

private final class CameraPreviewTile: UIView {
    private(set) var previewLayer: AVCaptureVideoPreviewLayer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0.1, alpha: 1)
        layer.cornerCurve = .continuous
        layer.borderColor = UIColor.white.withAlphaComponent(0.85).cgColor
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { nil }

    func setLayer(_ l: AVCaptureVideoPreviewLayer?) {
        if previewLayer !== l { previewLayer?.removeFromSuperlayer() }
        previewLayer = l
        if let l = l {
            l.removeFromSuperlayer()
            l.videoGravity = .resizeAspectFill
            layer.insertSublayer(l, at: 0)
            l.frame = bounds
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer?.frame = bounds
        CATransaction.commit()
    }
}

final class CameraPreviewBox: UIView, CameraHUDTouchBlocking {
    enum Corner { case topLeft, topRight, bottomLeft, bottomRight }

    var topInset: CGFloat = 100
    var bottomInset: CGFloat = 120
    /// V43 : écran en paysage → aperçu au format paysage (l'image reste droite).
    var isLandscape = false {
        didSet {
            guard oldValue != isLandscape else { return }
            setNeedsLayout()
            snap(animated: false)
        }
    }
    private var corner: Corner = .topRight
    private var large = false
    private var swapped = false
    private var layers: [AVCaptureDevice.Position: AVCaptureVideoPreviewLayer] = [:]
    private let mainTile = CameraPreviewTile()
    private let miniTile = CameraPreviewTile()

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.4
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: 4)
        addSubview(mainTile)
        mainTile.addSubview(miniTile)
        mainTile.layer.borderWidth = 1.5
        miniTile.layer.borderWidth = 1.5
        miniTile.isHidden = true

        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        addGestureRecognizer(tap)
        miniTile.isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityLabel = "Aperçu de la caméra. Toucher pour agrandir, glisser pour déplacer."
    }

    required init?(coder: NSCoder) { nil }

    func adopt(_ newLayers: [AVCaptureDevice.Position: AVCaptureVideoPreviewLayer]) {
        layers = newLayers
        swapped = false
        assign()
    }

    private func assign() {
        let primary = layers[.back] ?? layers[.front]
        let secondary: AVCaptureVideoPreviewLayer? = layers.count > 1 ? layers[.front] : nil
        let pair = (swapped && secondary != nil) ? (secondary, primary) : (primary, secondary)
        mainTile.setLayer(nil)
        miniTile.setLayer(nil)
        mainTile.setLayer(pair.0)
        miniTile.setLayer(pair.1)
        miniTile.isHidden = pair.1 == nil
        setNeedsLayout()
    }

    private var boxSize: CGSize {
        // Plus grand sur iPad
        let pad = traitCollection.horizontalSizeClass == .regular && traitCollection.verticalSizeClass == .regular
        let short: CGFloat = (large ? 150 : 96) * (pad ? 1.4 : 1)
        let long = (short * 16 / 9).rounded()
        return isLandscape ? CGSize(width: long, height: short) : CGSize(width: short, height: long)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        mainTile.frame = bounds
        mainTile.layer.cornerRadius = large ? 18 : 14
        if isLandscape {
            let mh = (bounds.height * 0.38).rounded()
            miniTile.frame = CGRect(x: 6, y: 6, width: (mh * 16 / 9).rounded(), height: mh)
        } else {
            let mw = (bounds.width * 0.38).rounded()
            miniTile.frame = CGRect(x: 6, y: 6, width: mw, height: (mw * 16 / 9).rounded())
        }
        miniTile.layer.cornerRadius = 8
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: mainTile.layer.cornerRadius).cgPath
    }

    private func frame(for c: Corner, in host: UIView) -> CGRect {
        let s = boxSize
        let safe = host.safeAreaInsets
        let m: CGFloat = 12
        let left = safe.left + m
        let right = host.bounds.width - safe.right - m - s.width
        let top = safe.top + topInset
        let bottom = max(top, host.bounds.height - safe.bottom - bottomInset - s.height)
        switch c {
        case .topLeft: return CGRect(x: left, y: top, width: s.width, height: s.height)
        case .topRight: return CGRect(x: right, y: top, width: s.width, height: s.height)
        case .bottomLeft: return CGRect(x: left, y: bottom, width: s.width, height: s.height)
        case .bottomRight: return CGRect(x: right, y: bottom, width: s.width, height: s.height)
        }
    }

    func snap(animated: Bool) {
        guard let host = superview, host.bounds.width > 0 else { return }
        let target = frame(for: corner, in: host)
        if animated {
            UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0.4, options: [.allowUserInteraction]) {
                self.frame = target
                self.layoutIfNeeded()
            }
        } else {
            frame = target
        }
    }

    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        guard let host = superview else { return }
        switch g.state {
        case .changed:
            let t = g.translation(in: host)
            center = CGPoint(x: center.x + t.x, y: center.y + t.y)
            g.setTranslation(.zero, in: host)
        case .ended, .cancelled:
            let v = g.velocity(in: host)
            let projected = CGPoint(x: center.x + v.x * 0.15, y: center.y + v.y * 0.15)
            let isLeft = projected.x < host.bounds.midX
            let isTop = projected.y < host.bounds.midY
            corner = isTop ? (isLeft ? .topLeft : .topRight) : (isLeft ? .bottomLeft : .bottomRight)
            ThemeManager.shared.selectionHaptic()
            snap(animated: true)
        default:
            break
        }
    }

    /// Toucher la vignette = inverser les caméras ; toucher ailleurs = agrandir / réduire.
    @objc private func onTap(_ g: UITapGestureRecognizer) {
        ThemeManager.shared.haptic(.light)
        let p = g.location(in: mainTile)
        if !miniTile.isHidden, miniTile.frame.insetBy(dx: -6, dy: -6).contains(p) {
            swapped.toggle()
            assign()
        } else {
            large.toggle()
            snap(animated: true)
        }
    }
}

// MARK: - V43 : calque du bouton caméra

/// Vue transparente qui ne capte que les touches sur ses sous-vues (bouton, pastille REC,
/// aperçu). Placée AU-DESSUS du lecteur (et non dans sa hiérarchie), elle reste visible
/// pendant la lecture, que les commandes du lecteur soient affichées ou masquées.
final class CameraOverlayContainerView: UIView {
    var onLayout: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}
