//
//  CameraRecordingsViewController_V43.swift
//  unusable_app
//
//  V43 (bêta) : appui long → « Voir la vidéo d'origine » : liste de la (ou des) vidéo(s)
//  lue(s) pendant l'enregistrement (plusieurs avec les Shorties), avec le moment où
//  chacune a commencé. Toucher une vidéo = ouvrir sa fiche.
//
//  V42 (bêta) : « Mes enregistrements » — vidéos filmées pendant la lecture.
//  Privées : stockées dans l'app (jamais ajoutées à Photos automatiquement), chiffrées
//  par iOS, exclues d'iCloud, protégées par le verrou calculatrice. Lecture (deux
//  caméras = incrustation), partage, export Photos à la demande, renommer, supprimer.
//

import AVFoundation
import AVKit
import Photos
import UIKit

final class CameraRecordingsViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let emptyView = UIStackView()
    private weak var playerController: AVPlayerViewController?
    private var items: [CameraRecording] { CameraRecordingStore.shared.recordings }

    /// Ouvre la bibliothèque par-dessus l'écran affiché (bandeau « Voir »).
    static func presentFromTop() {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        guard let root = windows.first(where: { $0.isKeyWindow })?.rootViewController ?? windows.first?.rootViewController else { return }
        var top = root
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        if let nav = top as? UINavigationController, nav.viewControllers.first is CameraRecordingsViewController { return }
        let nav = UINavigationController(rootViewController: CameraRecordingsViewController())
        nav.modalPresentationStyle = .pageSheet
        top.present(nav, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Mes enregistrements"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.largeTitleDisplayMode = .never

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 96
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.register(RecordingCell.self, forCellReuseIdentifier: RecordingCell.reuseID)
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        setupEmptyView()

        if navigationController?.viewControllers.first === self, presentingViewController != nil {
            navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
                self?.dismiss(animated: true)
            })
        }
        updateNavMenu()

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(reload), name: .didUpdateCameraRecordings, object: nil)
        nc.addObserver(self, selector: #selector(onLocked), name: .didEngageAppLock, object: nil)
        nc.addObserver(self, selector: #selector(onLocked), name: UIApplication.didEnterBackgroundNotification, object: nil)
        reload()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupEmptyView() {
        let icon = UIImageView(image: UIImage(systemName: "video.badge.plus",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 44, weight: .regular)))
        icon.tintColor = .tertiaryLabel
        let title = UILabel()
        title.text = "Aucun enregistrement"
        title.font = .systemFont(ofSize: 20, weight: .bold)
        let body = UILabel()
        body.text = "Pendant (ou juste avant) une vidéo, touchez le bouton 🎥 pour filmer avec la caméra avant, arrière ou les deux. La caméra ne s'allume que lorsque vous le demandez."
        body.font = .systemFont(ofSize: 15)
        body.textColor = .secondaryLabel
        body.numberOfLines = 0
        body.textAlignment = .center
        emptyView.axis = .vertical
        emptyView.alignment = .center
        emptyView.spacing = 10
        [icon, title, body].forEach { emptyView.addArrangedSubview($0) }
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyView)
        NSLayoutConstraint.activate([
            emptyView.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor, constant: -30),
            emptyView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 36),
            emptyView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -36)
        ])
    }

    private func updateNavMenu() {
        let deleteAll = UIAction(title: "Tout supprimer", image: UIImage(systemName: "trash"), attributes: items.isEmpty ? [.disabled, .destructive] : .destructive) { [weak self] _ in
            self?.confirmDeleteAll()
        }
        let info = UIAction(title: "Confidentialité", image: UIImage(systemName: "lock.shield")) { [weak self] _ in
            self?.showPrivacyInfo()
        }
        let menu = UIMenu(children: [info, deleteAll])
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: nil, image: UIImage(systemName: "ellipsis.circle"), primaryAction: nil, menu: menu)
    }

    @objc private func reload() {
        emptyView.isHidden = !items.isEmpty
        tableView.isHidden = items.isEmpty
        tableView.reloadData()
        updateNavMenu()
    }

    @objc private func onLocked() {
        playerController?.player?.pause()
        playerController?.dismiss(animated: false)
    }

    // MARK: Table

    func numberOfSections(in tableView: UITableView) -> Int { 1 }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { items.count }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        CameraRecordingStore.shared.summaryText
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "🔒 Privés : stockés uniquement dans l'app, chiffrés par iOS, jamais envoyés sur Internet ni ajoutés à Photos sans votre accord, et protégés par le verrouillage."
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: RecordingCell.reuseID, for: indexPath) as! RecordingCell
        let r = items[indexPath.row]
        cell.configure(with: r)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        play(items[indexPath.row])
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let r = items[indexPath.row]
        let del = UIContextualAction(style: .destructive, title: "Supprimer") { _, _, done in
            CameraRecordingStore.shared.delete(id: r.id)
            ThemeManager.shared.notificationHaptic(.success)
            done(true)
        }
        del.image = UIImage(systemName: "trash.fill")
        let share = UIContextualAction(style: .normal, title: "Partager") { [weak self] _, _, done in
            self?.share(r, from: indexPath)
            done(true)
        }
        share.image = UIImage(systemName: "square.and.arrow.up")
        share.backgroundColor = .systemBlue
        return UISwipeActionsConfiguration(actions: [del, share])
    }

    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        let r = items[indexPath.row]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self = self else { return nil }
            var actions: [UIMenuElement] = [
                UIAction(title: "Lire", image: UIImage(systemName: "play.fill")) { _ in self.play(r) },
                UIAction(title: "Partager…", image: UIImage(systemName: "square.and.arrow.up")) { _ in self.share(r, from: indexPath) },
                UIAction(title: "Enregistrer dans Photos", image: UIImage(systemName: "photo.on.rectangle")) { _ in self.saveToPhotos(r) }
            ]
            let sources = r.allSources
            let originTitle = sources.count > 1 ? "Voir les vidéos d'origine (\(sources.count))" : "Voir la vidéo d'origine"
            let origin = UIAction(title: originTitle, image: UIImage(systemName: "play.rectangle.on.rectangle")) { _ in
                self.showSources(r)
            }
            if sources.isEmpty {
                origin.attributes = .disabled
                origin.subtitle = "Aucune vidéo notée pour cet enregistrement"
            }
            actions.insert(origin, at: 1)
            actions.append(UIAction(title: "Renommer", image: UIImage(systemName: "pencil")) { _ in self.rename(r) })
            actions.append(UIAction(title: "Supprimer", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                self.confirmDelete(r)
            })
            let header: String
            if sources.count > 1 {
                header = "Pendant \(sources.count) vidéos"
            } else {
                header = sources.first?.title.map { "Pendant « \($0) »" } ?? ""
            }
            return UIMenu(title: header, children: actions)
        }
    }

    // MARK: Actions

    private func showSources(_ r: CameraRecording) {
        let list = RecordingSourcesViewController(recording: r)
        if let nav = navigationController {
            nav.pushViewController(list, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: list)
            nav.modalPresentationStyle = .pageSheet
            present(nav, animated: true)
        }
    }

    private func play(_ r: CameraRecording) {
        var progress: UIAlertController?
        if r.files.count > 1 {
            let a = UIAlertController(title: "Ouverture…", message: "Déchiffrement des deux caméras.", preferredStyle: .alert)
            present(a, animated: true)
            progress = a
        }
        RecordingComposer.prepare(for: r) { [weak self] c in
            let go: () -> Void = { self?.startPlaying(c) }
            if let p = progress { p.dismiss(animated: true, completion: go) } else { go() }
        }
    }

    private func startPlaying(_ c: RecordingComposer.Prepared?) {
        guard let c = c else {
            alert("Lecture impossible", "Le fichier est introuvable.")
            return
        }
        if !CameraRecorder.shared.overridesAudioSession {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        let item = AVPlayerItem(asset: c.asset)
        item.videoComposition = c.video
        let pvc = VaultPlayerViewController()
        pvc.temporaryFiles = c.temps
        pvc.player = AVPlayer(playerItem: item)
        pvc.allowsPictureInPicturePlayback = false
        pvc.modalPresentationStyle = .fullScreen
        playerController = pvc
        present(pvc, animated: true) { pvc.player?.play() }
    }

    private func withExport(_ r: CameraRecording, _ then: @escaping (URL) -> Void) {
        let needsExport = true   // V43.3 : déchiffrement d'une copie temporaire
        var progress: UIAlertController?
        if needsExport {
            let a = UIAlertController(title: "Préparation…",
                                      message: r.files.count > 1 ? "Déchiffrement et assemblage des deux caméras." : "Déchiffrement de la vidéo.",
                                      preferredStyle: .alert)
            present(a, animated: true)
            progress = a
        }
        RecordingComposer.exportableURL(for: r) { [weak self] url in
            let finish = {
                guard let url = url else {
                    self?.alert("Export impossible", "La vidéo n'a pas pu être préparée.")
                    return
                }
                then(url)
            }
            if let p = progress {
                p.dismiss(animated: true, completion: finish)
            } else {
                finish()
            }
        }
    }

    private func share(_ r: CameraRecording, from indexPath: IndexPath) {
        withExport(r) { [weak self] url in
            guard let self = self else { return }
            let ac = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            ac.popoverPresentationController?.sourceView = self.tableView.cellForRow(at: indexPath) ?? self.view
            ac.completionWithItemsHandler = { _, _, _, _ in
                // Ne laisser aucune copie temporaire en clair
                if url.path.hasPrefix(FileManager.default.temporaryDirectory.path) {
                    try? FileManager.default.removeItem(at: url)
                }
            }
            self.present(ac, animated: true)
        }
    }

    private func saveToPhotos(_ r: CameraRecording) {
        let confirm = UIAlertController(
            title: "Enregistrer dans Photos ?",
            message: "La vidéo sera copiée dans la photothèque de l'iPhone : elle ne sera plus protégée par le verrouillage de calcul'ette.",
            preferredStyle: .alert
        )
        confirm.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        confirm.addAction(UIAlertAction(title: "Enregistrer", style: .default) { [weak self] _ in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                DispatchQueue.main.async {
                    guard status == .authorized || status == .limited else {
                        self?.alert("Accès refusé", "Autorisez l'ajout de photos dans Réglages › calcul'ette › Photos.")
                        return
                    }
                    self?.withExport(r) { url in
                        PHPhotoLibrary.shared().performChanges({
                            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
                        }) { ok, _ in
                            DispatchQueue.main.async {
                                if url.path.hasPrefix(FileManager.default.temporaryDirectory.path) {
                                    try? FileManager.default.removeItem(at: url)
                                }
                                if ok { ThemeManager.shared.notificationHaptic(.success) }
                                self?.alert(ok ? "Enregistré dans Photos" : "Échec", ok ? nil : "La vidéo n'a pas pu être ajoutée.")
                            }
                        }
                    }
                }
            }
        })
        present(confirm, animated: true)
    }

    private func rename(_ r: CameraRecording) {
        let a = UIAlertController(title: "Renommer", message: nil, preferredStyle: .alert)
        a.addTextField { tf in
            tf.text = r.customTitle
            tf.placeholder = r.displayTitle
            tf.clearButtonMode = .whileEditing
            tf.autocapitalizationType = .sentences
        }
        a.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            CameraRecordingStore.shared.rename(id: r.id, to: a.textFields?.first?.text)
        })
        present(a, animated: true)
    }

    private func confirmDelete(_ r: CameraRecording) {
        let a = UIAlertController(title: "Supprimer cet enregistrement ?", message: "\(OfflineFormat.bytes(r.bytes)) seront libérés. Action définitive.", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        a.addAction(UIAlertAction(title: "Supprimer", style: .destructive) { _ in
            CameraRecordingStore.shared.delete(id: r.id)
            ThemeManager.shared.notificationHaptic(.success)
        })
        present(a, animated: true)
    }

    private func confirmDeleteAll() {
        let store = CameraRecordingStore.shared
        let a = UIAlertController(title: "Supprimer tous les enregistrements ?", message: "\(OfflineFormat.bytes(store.totalBytes)) seront libérés. Action définitive.", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        a.addAction(UIAlertAction(title: "Tout supprimer", style: .destructive) { _ in
            store.deleteAll()
            ThemeManager.shared.notificationHaptic(.success)
        })
        present(a, animated: true)
    }

    private func showPrivacyInfo() {
        alert("Confidentialité", """
        • La caméra et le micro ne s'allument que lorsque vous touchez « Filmer » ; la pastille rouge REC reste visible tant qu'ils sont actifs.
        • L'enregistrement s'arrête automatiquement si vous quittez la vidéo, si l'app passe en arrière-plan ou se verrouille.
        • Les vidéos restent dans l'app, chiffrées par iOS, exclues des sauvegardes iCloud et jamais envoyées sur Internet.
        • Rien n'est ajouté à Photos sans votre confirmation.
        """)
    }

    private func alert(_ title: String, _ message: String?) {
        let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .cancel))
        if presentedViewController == nil {
            present(a, animated: true)
        }
    }
}

// MARK: - Cellule

private final class RecordingCell: UITableViewCell {
    static let reuseID = "RecordingCell"

    private let thumb = UIImageView()
    private let titleLabel = UILabel()
    private let detailLabelV = UILabel()
    private let sourceLabel = UILabel()
    private let modeBadge = UIImageView()
    private var recordingID: String?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        accessoryType = .disclosureIndicator

        thumb.contentMode = .scaleAspectFill
        thumb.clipsToBounds = true
        thumb.layer.cornerRadius = 8
        thumb.layer.cornerCurve = .continuous
        thumb.backgroundColor = .tertiarySystemFill
        thumb.translatesAutoresizingMaskIntoConstraints = false

        modeBadge.tintColor = .white
        modeBadge.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        modeBadge.layer.cornerRadius = 9
        modeBadge.contentMode = .center
        modeBadge.translatesAutoresizingMaskIntoConstraints = false
        thumb.addSubview(modeBadge)

        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.numberOfLines = 1
        detailLabelV.font = .systemFont(ofSize: 13)
        detailLabelV.textColor = .secondaryLabel
        sourceLabel.font = .systemFont(ofSize: 12)
        sourceLabel.textColor = .tertiaryLabel
        sourceLabel.numberOfLines = 1

        let texts = UIStackView(arrangedSubviews: [titleLabel, detailLabelV, sourceLabel])
        texts.axis = .vertical
        texts.spacing = 3
        texts.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(thumb)
        contentView.addSubview(texts)
        NSLayoutConstraint.activate([
            thumb.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            thumb.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            thumb.widthAnchor.constraint(equalToConstant: 46),
            thumb.heightAnchor.constraint(equalToConstant: 80),
            modeBadge.trailingAnchor.constraint(equalTo: thumb.trailingAnchor, constant: -3),
            modeBadge.bottomAnchor.constraint(equalTo: thumb.bottomAnchor, constant: -3),
            modeBadge.widthAnchor.constraint(equalToConstant: 18),
            modeBadge.heightAnchor.constraint(equalToConstant: 18),
            texts.leadingAnchor.constraint(equalTo: thumb.trailingAnchor, constant: 12),
            texts.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            texts.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumb.image = nil
        recordingID = nil
    }

    func configure(with r: CameraRecording) {
        recordingID = r.id
        titleLabel.text = r.displayTitle
        detailLabelV.text = r.detailText
        sourceLabel.text = r.sourceSummary
        sourceLabel.isHidden = r.sourceSummary == nil
        modeBadge.image = UIImage(systemName: r.mode.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .bold))
        let id = r.id
        CameraRecordingStore.shared.thumbnail(for: r) { [weak self] img in
            guard let self = self, self.recordingID == id else { return }
            self.thumb.image = img
        }
    }
}

// MARK: - V43 : vidéos d'origine

/// Liste des vidéos lues pendant un enregistrement (ordre chronologique).
final class RecordingSourcesViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let recording: CameraRecording
    private let sources: [RecordingSource]
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)

    init(recording: CameraRecording) {
        self.recording = recording
        self.sources = recording.allSources.sorted { $0.offset < $1.offset }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = sources.count > 1 ? "Vidéos d'origine" : "Vidéo d'origine"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.largeTitleDisplayMode = .never
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 84
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.register(RecordingSourceCell.self, forCellReuseIdentifier: RecordingSourceCell.reuseID)
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        if navigationController?.viewControllers.first === self {
            navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
                self?.dismiss(animated: true)
            })
        }
        NotificationCenter.default.addObserver(self, selector: #selector(onLocked), name: .didEngageAppLock, object: nil)
    }

    @objc private func onLocked() {
        if presentingViewController != nil, navigationController?.viewControllers.first === self {
            dismiss(animated: false)
        }
    }

    func numberOfSections(in tableView: UITableView) -> Int { 1 }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { max(1, sources.count) }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        recording.displayTitle
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if sources.isEmpty { return nil }
        return sources.count > 1
            ? "\(sources.count) vidéos lues pendant l'enregistrement, dans l'ordre. Touchez une vidéo pour ouvrir sa fiche."
            : "Touchez la vidéo pour ouvrir sa fiche."
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: RecordingSourceCell.reuseID, for: indexPath) as! RecordingSourceCell
        if sources.isEmpty {
            cell.configureEmpty()
        } else {
            let src = sources[indexPath.row]
            cell.configure(with: src, index: indexPath.row + 1, total: sources.count,
                           video: Self.resolveVideo(src))
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.row < sources.count, let v = Self.resolveVideo(sources[indexPath.row]) else { return }
        ThemeManager.shared.selectionHaptic()
        let d = VideoDetailViewController()
        d.video = v
        if let nav = navigationController {
            nav.pushViewController(d, animated: true)
        } else {
            present(d, animated: true)
        }
    }

    /// Vidéo complète si connue, sinon reconstruite (hors ligne ou identifiant seul).
    static func resolveVideo(_ src: RecordingSource) -> Video? {
        if let v = src.video { return v }
        guard let id = src.videoID, !id.isEmpty else { return nil }
        if let e = OfflineDownloadManager.shared.entry(for: id) { return e.video }
        return Video(video_id: id, title: src.title, duration: nil, views: nil, rating: nil, ratings: nil,
                     publish_date: nil, thumb: nil, default_thumb: nil, thumbs: nil, tags: nil,
                     pornstars: nil, categories: nil,
                     url: "https://fr.pornhub.com/view_video.php?viewkey=\(id)", segment: nil)
    }
}

private final class RecordingSourceCell: UITableViewCell {
    static let reuseID = "RecordingSourceCell_V43"

    private let thumb = UIImageView()
    private let indexBadge = UILabel()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        thumb.contentMode = .scaleAspectFill
        thumb.clipsToBounds = true
        thumb.layer.cornerRadius = 8
        thumb.layer.cornerCurve = .continuous
        thumb.backgroundColor = .tertiarySystemFill
        thumb.tintColor = .secondaryLabel
        thumb.translatesAutoresizingMaskIntoConstraints = false

        indexBadge.font = .monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        indexBadge.textColor = .white
        indexBadge.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        indexBadge.textAlignment = .center
        indexBadge.layer.cornerRadius = 9
        indexBadge.clipsToBounds = true
        indexBadge.translatesAutoresizingMaskIntoConstraints = false
        thumb.addSubview(indexBadge)

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.numberOfLines = 2
        metaLabel.font = .systemFont(ofSize: 12)
        metaLabel.textColor = .secondaryLabel

        let texts = UIStackView(arrangedSubviews: [titleLabel, metaLabel])
        texts.axis = .vertical
        texts.spacing = 3
        texts.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(thumb)
        contentView.addSubview(texts)
        NSLayoutConstraint.activate([
            thumb.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            thumb.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            thumb.widthAnchor.constraint(equalToConstant: 104),
            thumb.heightAnchor.constraint(equalToConstant: 60),
            indexBadge.leadingAnchor.constraint(equalTo: thumb.leadingAnchor, constant: 4),
            indexBadge.topAnchor.constraint(equalTo: thumb.topAnchor, constant: 4),
            indexBadge.heightAnchor.constraint(equalToConstant: 18),
            indexBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 18),
            texts.leadingAnchor.constraint(equalTo: thumb.trailingAnchor, constant: 12),
            texts.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            texts.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumb.cancelImageLoad()
        thumb.image = nil
    }

    func configureEmpty() {
        titleLabel.text = "Aucune vidéo notée"
        metaLabel.text = "Cet enregistrement a été fait sans vidéo identifiée."
        indexBadge.isHidden = true
        thumb.contentMode = .center
        thumb.image = UIImage(systemName: "film")
        accessoryType = .none
        selectionStyle = .none
    }

    func configure(with src: RecordingSource, index: Int, total: Int, video: Video?) {
        titleLabel.text = src.title ?? video?.title ?? "Vidéo"
        var meta = ["Début à \(OfflineFormat.time(src.offset))"]
        if let d = video?.duration, !d.isEmpty { meta.append(d) }
        if let id = src.videoID, OfflineDownloadManager.shared.isDownloaded(id) { meta.append("Hors ligne") }
        metaLabel.text = meta.joined(separator: " · ")
        indexBadge.text = " \(index) "
        indexBadge.isHidden = total < 2
        accessoryType = video != nil ? .disclosureIndicator : .none
        selectionStyle = video != nil ? .default : .none
        thumb.contentMode = .scaleAspectFill
        if let v = video, let url = VideoCell.rankedThumbnailURLs(for: v).first {
            thumb.setImage(with: url, placeholder: nil)
        } else if let id = src.videoID,
                  let img = OfflineDownloadManager.shared.localThumbnail(for: id) {
            thumb.image = img
        } else {
            thumb.contentMode = .center
            thumb.image = UIImage(systemName: "play.rectangle")
        }
    }
}


/// V43.3 : lecteur qui supprime les copies déchiffrées temporaires dès sa fermeture.
final class VaultPlayerViewController: AVPlayerViewController {
    var temporaryFiles: [URL] = []

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            RecordingComposer.removeTemps(temporaryFiles)
            temporaryFiles = []
        }
    }

    deinit {
        RecordingComposer.removeTemps(temporaryFiles)
    }
}
