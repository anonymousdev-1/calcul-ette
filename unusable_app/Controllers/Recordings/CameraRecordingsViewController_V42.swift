//
//  CameraRecordingsViewController_V42.swift
//  unusable_app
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
            if let v = r.sourceVideo {
                actions.append(UIAction(title: "Revoir la vidéo", image: UIImage(systemName: "play.rectangle")) { _ in
                    let d = VideoDetailViewController()
                    d.video = v
                    if let nav = self.navigationController {
                        nav.pushViewController(d, animated: true)
                    } else {
                        self.present(d, animated: true)
                    }
                })
            }
            actions.append(UIAction(title: "Renommer", image: UIImage(systemName: "pencil")) { _ in self.rename(r) })
            actions.append(UIAction(title: "Supprimer", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                self.confirmDelete(r)
            })
            return UIMenu(title: r.sourceTitle.map { "Pendant « \($0) »" } ?? "", children: actions)
        }
    }

    // MARK: Actions

    private func play(_ r: CameraRecording) {
        guard let c = RecordingComposer.composition(for: r) else {
            alert("Lecture impossible", "Le fichier est introuvable.")
            return
        }
        if !CameraRecorder.shared.overridesAudioSession {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        let item = AVPlayerItem(asset: c.asset)
        item.videoComposition = c.video
        let pvc = AVPlayerViewController()
        pvc.player = AVPlayer(playerItem: item)
        pvc.allowsPictureInPicturePlayback = false
        pvc.modalPresentationStyle = .fullScreen
        playerController = pvc
        present(pvc, animated: true) { pvc.player?.play() }
    }

    private func withExport(_ r: CameraRecording, _ then: @escaping (URL) -> Void) {
        let needsExport = r.files.count > 1
        var progress: UIAlertController?
        if needsExport {
            let a = UIAlertController(title: "Préparation…", message: "Assemblage des deux caméras en une seule vidéo.", preferredStyle: .alert)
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
        sourceLabel.text = r.sourceTitle.map { "▶︎ \($0)" }
        sourceLabel.isHidden = r.sourceTitle == nil
        modeBadge.image = UIImage(systemName: r.mode.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .bold))
        let id = r.id
        CameraRecordingStore.shared.thumbnail(for: r) { [weak self] img in
            guard let self = self, self.recordingID == id else { return }
            self.thumb.image = img
        }
    }
}
