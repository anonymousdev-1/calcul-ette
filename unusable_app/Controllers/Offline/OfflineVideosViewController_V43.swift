//
//  OfflineVideosViewController_V43.swift
//  unusable_app
//
//  V43 (bêta) : état du moteur intelligent sur chaque téléchargement (« Ralenti pendant
//  la lecture », « En attente du réseau », « Nouvel essai dans 8 s », « Reprise après
//  fermeture de l'app… ») ; « Réessayer » reprend là où ça s'est arrêté ; « Recommencer
//  depuis le début » en option ; lecture plus large sur iPad (largeur lisible).
//
//  V41 (bêta) : « Vidéos hors ligne » façon Netflix — accessible en permanence depuis
//  l'onglet Compte (même sans connexion et sans être connecté à un compte).
//    • Espace utilisé / disponible, téléchargements en cours (%, pause, reprise, annulation)
//    • Lecture 100 % hors ligne, reprise là où vous vous êtes arrêté
//    • Glisser pour supprimer, menu contextuel, « Tout supprimer »
//

import UIKit

final class OfflineVideosViewController: UIViewController {
    var showsCloseButton = false

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let emptyView = UIStackView()
    private let storageLabel = UILabel()
    private let storageBar = UIProgressView(progressViewStyle: .bar)
    private let networkLabel = UILabel()

    private var active: [OfflineVideo] = []
    private var done: [OfflineVideo] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Vidéos hors ligne"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.largeTitleDisplayMode = .always

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.cellLayoutMarginsFollowReadableWidth = true  // V43 : iPad
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 86
        tableView.register(OfflineVideoCell.self, forCellReuseIdentifier: OfflineVideoCell.reuseID)
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        setupHeader()
        setupEmptyView()
        updateNavItems()

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(onOfflineChanged(_:)), name: .didUpdateOfflineDownloads, object: nil)
        nc.addObserver(self, selector: #selector(onNetworkChanged), name: .didChangeNetworkStatus, object: nil)
        nc.addObserver(self, selector: #selector(reloadAll), name: .didUpdatePlaybackPositions, object: nil)
        nc.addObserver(self, selector: #selector(onAppLocked), name: .didEngageAppLock, object: nil)

        OfflineDownloadManager.shared.start()
        reloadAll()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.navigationBar.prefersLargeTitles = true
        reloadAll()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.navigationBar.prefersLargeTitles = false
    }

    // MARK: - UI

    private func setupHeader() {
        let header = UIView(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: 96))
        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = 14
        card.layer.cornerCurve = .continuous
        header.addSubview(card)

        storageLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        storageLabel.textColor = .secondaryLabel
        storageLabel.numberOfLines = 2
        storageBar.trackTintColor = .tertiarySystemFill
        storageBar.progressTintColor = ThemeManager.shared.accentColor
        storageBar.layer.cornerRadius = 3
        storageBar.clipsToBounds = true
        networkLabel.font = .systemFont(ofSize: 12, weight: .medium)
        networkLabel.textColor = .systemOrange
        networkLabel.numberOfLines = 1

        let stack = UIStackView(arrangedSubviews: [storageLabel, storageBar, networkLabel])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: header.topAnchor, constant: 6),
            card.leadingAnchor.constraint(equalTo: header.layoutMarginsGuide.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: header.layoutMarginsGuide.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -4),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -10),
            storageBar.heightAnchor.constraint(equalToConstant: 6)
        ])
        header.preservesSuperviewLayoutMargins = true
        tableView.tableHeaderView = header
    }

    private func setupEmptyView() {
        let icon = UIImageView(image: UIImage(systemName: "arrow.down.circle",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 54, weight: .light)))
        icon.tintColor = ThemeManager.shared.accentColor
        icon.contentMode = .scaleAspectFit

        let title = UILabel()
        title.text = "Aucune vidéo hors ligne"
        title.font = .systemFont(ofSize: 20, weight: .bold)
        title.textAlignment = .center

        let sub = UILabel()
        sub.text = "Sur la fiche d'une vidéo, touchez « Télécharger hors ligne » (maintenez pour choisir la qualité). Dans les Shorties : maintenez le centre de l'écran › « Télécharger hors ligne ».\n\nLes vidéos téléchargées se lisent sans connexion."
        sub.font = .systemFont(ofSize: 15)
        sub.textColor = .secondaryLabel
        sub.numberOfLines = 0
        sub.textAlignment = .center

        emptyView.axis = .vertical
        emptyView.alignment = .center
        emptyView.spacing = 12
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        [icon, title, sub].forEach { emptyView.addArrangedSubview($0) }
        view.addSubview(emptyView)
        NSLayoutConstraint.activate([
            emptyView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyView.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: 30),
            emptyView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 36),
            emptyView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -36)
        ])
    }

    private func updateNavItems() {
        let mgr = OfflineDownloadManager.shared
        var actions: [UIMenuElement] = []
        if mgr.entries.contains(where: { $0.isActive }) {
            actions.append(UIAction(title: "Tout mettre en pause", image: UIImage(systemName: "pause.circle")) { _ in
                OfflineDownloadManager.shared.pauseAll()
            })
        }
        if mgr.entries.contains(where: { $0.state == .paused || $0.state == .failed }) {
            actions.append(UIAction(title: "Tout reprendre", image: UIImage(systemName: "play.circle")) { _ in
                OfflineDownloadManager.shared.resumeAll()
            })
        }
        if !mgr.entries.isEmpty {
            actions.append(UIAction(title: "Tout supprimer", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                self?.confirmDeleteAll()
            })
        }
        actions.append(UIAction(title: "Qualité : \(AppSettings.shared.offlineQuality)p", image: UIImage(systemName: "dial.medium")) { [weak self] _ in
            self?.presentQualityPicker()
        })
        let more = UIBarButtonItem(title: nil, image: UIImage(systemName: "ellipsis.circle"), primaryAction: nil, menu: UIMenu(children: actions))
        navigationItem.rightBarButtonItem = more

        if showsCloseButton {
            navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
                self?.dismiss(animated: true)
            })
        }
    }

    private func updateHeader() {
        let mgr = OfflineDownloadManager.shared
        let used = mgr.totalBytes
        var freeBytes: Int64 = 0
        var totalBytes: Int64 = 0
        if let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            freeBytes = values.volumeAvailableCapacityForImportantUsage ?? 0
            totalBytes = Int64(values.volumeTotalCapacity ?? 0)
        }
        let count = done.count
        storageLabel.text = "\(count) vidéo\(count > 1 ? "s" : "") · \(OfflineFormat.bytes(used)) utilisés"
            + (freeBytes > 0 ? "\n\(OfflineFormat.bytes(freeBytes)) disponibles sur l'iPhone" : "")
        if totalBytes > 0 {
            let usedOther = max(0, totalBytes - freeBytes)
            storageBar.setProgress(Float(Double(usedOther) / Double(totalBytes)), animated: false)
        } else {
            storageBar.setProgress(0, animated: false)
        }
        storageBar.progressTintColor = ThemeManager.shared.accentColor
        let offline = !NetworkStatus.shared.isConnected
        networkLabel.isHidden = !offline
        networkLabel.text = offline ? "Vous êtes hors ligne — vos vidéos téléchargées restent disponibles." : nil

        let header = tableView.tableHeaderView
        let h: CGFloat = offline ? 112 : 92
        if let header = header, abs(header.frame.height - h) > 0.5 {
            header.frame.size.height = h
            tableView.tableHeaderView = header
        }
    }

    // MARK: - Données

    @objc private func reloadAll() {
        let entries = OfflineDownloadManager.shared.entries
        active = entries.filter { $0.state != .completed || !OfflineDownloadManager.shared.isDownloaded($0.id) }
        done = entries.filter { $0.state == .completed && OfflineDownloadManager.shared.isDownloaded($0.id) }
            .sorted { ($0.completedAt ?? $0.addedAt) > ($1.completedAt ?? $1.addedAt) }
        emptyView.isHidden = !entries.isEmpty
        tableView.reloadData()
        updateHeader()
        updateNavItems()
    }

    @objc private func onOfflineChanged(_ note: Notification) {
        let entries = OfflineDownloadManager.shared.entries
        let newActiveIDs = entries.filter { $0.state != .completed || !OfflineDownloadManager.shared.isDownloaded($0.id) }.map { $0.id }
        let newDoneIDs = Set(entries.filter { $0.state == .completed && OfflineDownloadManager.shared.isDownloaded($0.id) }.map { $0.id })
        let structural = newActiveIDs != active.map { $0.id } || newDoneIDs != Set(done.map { $0.id })
        if structural {
            reloadAll()
            return
        }
        // Mise à jour légère (progression)
        guard let id = note.object as? String,
              let idx = active.firstIndex(where: { $0.id == id }),
              let fresh = OfflineDownloadManager.shared.entry(for: id) else {
            updateHeader()
            return
        }
        let wasStateChange = active[idx].state != fresh.state
        active[idx] = fresh
        let ip = IndexPath(row: idx, section: activeSection)
        if let cell = tableView.cellForRow(at: ip) as? OfflineVideoCell {
            cell.configure(with: fresh)
        }
        if wasStateChange { updateNavItems() }
    }

    @objc private func onNetworkChanged() { updateHeader() }

    @objc private func onAppLocked() {
        presentedViewController?.dismiss(animated: false)
    }

    private var activeSection: Int { active.isEmpty ? -1 : 0 }
    private var doneSection: Int { active.isEmpty ? 0 : 1 }

    private func entry(at ip: IndexPath) -> OfflineVideo? {
        if ip.section == activeSection { return ip.row < active.count ? active[ip.row] : nil }
        if ip.section == doneSection { return ip.row < done.count ? done[ip.row] : nil }
        return nil
    }

    // MARK: - Actions

    private func play(_ e: OfflineVideo, fromBeginning: Bool = false) {
        guard let url = OfflineDownloadManager.shared.localPlaybackURL(for: e.id) else {
            showRetry(e, message: "Le fichier de cette vidéo est introuvable.")
            return
        }
        ThemeManager.shared.haptic(.medium)
        UserBookmarks.shared.recordWatchedVideo(e.video)
        let player = NativeVideoPlayerViewController(offlineURL: url)
        player.videoID = e.id
        player.allowResume = !fromBeginning
        player.onFailure = { [weak self] msg in
            self?.showRetry(e, message: "Lecture impossible. \(msg ?? "")")
        }
        present(player, animated: true)
    }

    private func handleTap(_ e: OfflineVideo) {
        let mgr = OfflineDownloadManager.shared
        switch e.state {
        case .completed:
            if mgr.isDownloaded(e.id) { play(e) } else { mgr.restartFromScratch(e.id) }
        case .downloading:
            ThemeManager.shared.haptic()
            mgr.pause(e.id)
        case .paused:
            ThemeManager.shared.haptic()
            mgr.resume(e.id)
        case .failed:
            guard NetworkStatus.shared.isConnected else {
                showMessage("Pas de connexion", "Reconnectez-vous à internet pour reprendre ce téléchargement.")
                return
            }
            ThemeManager.shared.haptic()
            mgr.retry(e.id)
        case .preparing:
            break
        }
    }

    private func openDetail(_ e: OfflineVideo) {
        let detail = VideoDetailViewController()
        detail.video = e.video
        detail.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            detail.sheetPresentationController?.detents = [.large()]
            detail.sheetPresentationController?.prefersGrabberVisible = true
            detail.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(detail, animated: true)
    }

    private func confirmDelete(_ e: OfflineVideo) {
        let alert = UIAlertController(title: "Supprimer le téléchargement ?",
                                      message: e.video.title,
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Supprimer", style: .destructive) { _ in
            ThemeManager.shared.notificationHaptic(.success)
            OfflineDownloadManager.shared.delete(e.id)
        })
        present(alert, animated: true)
    }

    private func confirmDeleteAll() {
        let mgr = OfflineDownloadManager.shared
        let alert = UIAlertController(title: "Supprimer toutes les vidéos hors ligne ?",
                                      message: "\(mgr.entries.count) élément\(mgr.entries.count > 1 ? "s" : "") · \(OfflineFormat.bytes(mgr.totalBytes)) seront libérés.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Tout supprimer", style: .destructive) { _ in
            ThemeManager.shared.notificationHaptic(.success)
            OfflineDownloadManager.shared.deleteAll()
        })
        present(alert, animated: true)
    }

    private func presentQualityPicker() {
        let sheet = UIAlertController(title: "Qualité des téléchargements",
                                      message: "Utilisée pour les prochains téléchargements. 720p = bon compromis taille / qualité.",
                                      preferredStyle: .actionSheet)
        for q in AppSettings.offlineQualityOptions {
            let mark = q == AppSettings.shared.offlineQuality ? " ✓" : ""
            sheet.addAction(UIAlertAction(title: "\(q)p\(mark)", style: .default) { [weak self] _ in
                AppSettings.shared.offlineQuality = q
                self?.updateNavItems()
            })
        }
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.barButtonItem = navigationItem.rightBarButtonItem
        }
        present(sheet, animated: true)
    }

    private func showRetry(_ e: OfflineVideo, message: String) {
        let alert = UIAlertController(title: "Vidéo hors ligne", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Retélécharger", style: .default) { _ in
            OfflineDownloadManager.shared.retry(e.id)
        })
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        present(alert, animated: true)
    }

    private func showMessage(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        present(alert, animated: true)
    }
}

// MARK: - Table

extension OfflineVideosViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int {
        (active.isEmpty ? 0 : 1) + (done.isEmpty ? 0 : 1)
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == activeSection ? active.count : done.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if section == activeSection { return "En cours" }
        return "Téléchargées · \(done.count)"
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard section == doneSection, !done.isEmpty else { return nil }
        return "Touchez pour lire sans connexion · glissez vers la gauche pour supprimer · maintenez pour plus d'options."
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: OfflineVideoCell.reuseID, for: indexPath) as! OfflineVideoCell
        if let e = entry(at: indexPath) { cell.configure(with: e) }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let e = entry(at: indexPath) else { return }
        handleTap(e)
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let e = entry(at: indexPath) else { return nil }
        let del = UIContextualAction(style: .destructive, title: e.state == .completed ? "Supprimer" : "Annuler") { _, _, done in
            ThemeManager.shared.notificationHaptic(.success)
            OfflineDownloadManager.shared.delete(e.id)
            done(true)
        }
        del.image = UIImage(systemName: "trash.fill")
        return UISwipeActionsConfiguration(actions: [del])
    }

    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard let e = entry(at: indexPath) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self = self else { return nil }
            var actions: [UIMenuElement] = []
            let mgr = OfflineDownloadManager.shared
            if e.state == .completed && mgr.isDownloaded(e.id) {
                actions.append(UIAction(title: "Lire", image: UIImage(systemName: "play.fill")) { [weak self] _ in self?.play(e) })
                if PlaybackPositionStore.shared.resumePosition(for: e.id) != nil {
                    actions.append(UIAction(title: "Lire depuis le début", image: UIImage(systemName: "backward.end.fill")) { [weak self] _ in
                        self?.play(e, fromBeginning: true)
                    })
                }
            }
            if e.state == .downloading || e.state == .preparing {
                actions.append(UIAction(title: "Mettre en pause", image: UIImage(systemName: "pause.fill")) { _ in mgr.pause(e.id) })
            }
            if e.state == .paused {
                actions.append(UIAction(title: "Reprendre", image: UIImage(systemName: "play.circle")) { _ in mgr.resume(e.id) })
            }
            if e.state == .failed {
                actions.append(UIAction(title: "Reprendre", image: UIImage(systemName: "arrow.clockwise")) { _ in mgr.retry(e.id) })
            }
            if e.state != .completed {
                actions.append(UIAction(title: "Recommencer depuis le début", image: UIImage(systemName: "arrow.counterclockwise")) { _ in
                    mgr.restartFromScratch(e.id)
                })
            }
            if NetworkStatus.shared.isConnected {
                actions.append(UIAction(title: "Ouvrir la fiche", image: UIImage(systemName: "info.circle")) { [weak self] _ in self?.openDetail(e) })
            }
            actions.append(UIAction(title: "Copier le lien", image: UIImage(systemName: "link")) { _ in
                UIPasteboard.general.string = e.video.url ?? "https://fr.pornhub.com/view_video.php?viewkey=\(e.id)"
            })
            actions.append(UIAction(title: e.state == .completed ? "Supprimer le téléchargement" : "Annuler le téléchargement",
                                    image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                self?.confirmDelete(e)
            })
            return UIMenu(title: e.video.title ?? "", children: actions)
        }
    }
}

// MARK: - Cellule

private final class OfflineVideoCell: UITableViewCell {
    static let reuseID = "OfflineVideoCell_V41"

    private let thumb = UIImageView()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let progress = UIProgressView(progressViewStyle: .default)
    private let watchedBar = ThumbProgressBar()
    private let statusIcon = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var currentID: String?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        thumb.translatesAutoresizingMaskIntoConstraints = false
        thumb.contentMode = .scaleAspectFill
        thumb.clipsToBounds = true
        thumb.layer.cornerRadius = 8
        thumb.layer.cornerCurve = .continuous
        thumb.backgroundColor = .tertiarySystemFill
        thumb.addSubview(watchedBar)

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.numberOfLines = 2
        metaLabel.font = .systemFont(ofSize: 12)
        metaLabel.textColor = .secondaryLabel
        metaLabel.numberOfLines = 2
        progress.progressTintColor = ThemeManager.shared.accentColor

        statusIcon.translatesAutoresizingMaskIntoConstraints = false
        statusIcon.contentMode = .scaleAspectFit
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.hidesWhenStopped = true

        let textStack = UIStackView(arrangedSubviews: [titleLabel, metaLabel, progress])
        textStack.axis = .vertical
        textStack.spacing = 4
        textStack.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(thumb)
        contentView.addSubview(textStack)
        contentView.addSubview(statusIcon)
        contentView.addSubview(spinner)

        NSLayoutConstraint.activate([
            thumb.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            thumb.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            thumb.widthAnchor.constraint(equalToConstant: 112),
            thumb.heightAnchor.constraint(equalToConstant: 63),

            watchedBar.leadingAnchor.constraint(equalTo: thumb.leadingAnchor),
            watchedBar.trailingAnchor.constraint(equalTo: thumb.trailingAnchor),
            watchedBar.bottomAnchor.constraint(equalTo: thumb.bottomAnchor),
            watchedBar.heightAnchor.constraint(equalToConstant: 3),

            statusIcon.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            statusIcon.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            statusIcon.widthAnchor.constraint(equalToConstant: 26),
            statusIcon.heightAnchor.constraint(equalToConstant: 26),
            spinner.centerXAnchor.constraint(equalTo: statusIcon.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: statusIcon.centerYAnchor),

            textStack.leadingAnchor.constraint(equalTo: thumb.trailingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(equalTo: statusIcon.leadingAnchor, constant: -10),
            textStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumb.cancelImageLoad()
        thumb.image = nil
        currentID = nil
    }

    func configure(with e: OfflineVideo) {
        let accent = ThemeManager.shared.accentColor
        if currentID != e.id {
            currentID = e.id
            TitleTranslator.shared.apply(e.video.title ?? "Vidéo", to: titleLabel)
            if let local = OfflineDownloadManager.shared.localThumbnail(for: e.id) {
                thumb.image = local
            } else if let url = VideoCell.rankedThumbnailURLs(for: e.video).first {
                thumb.setImage(with: url, placeholder: UIImage(systemName: "film"))
            }
        } else if thumb.image == nil, let local = OfflineDownloadManager.shared.localThumbnail(for: e.id) {
            thumb.image = local
        }

        if let f = PlaybackPositionStore.shared.fraction(for: e.id) {
            watchedBar.fraction = CGFloat(f)
            watchedBar.isHidden = false
        } else {
            watchedBar.isHidden = true
        }

        var meta: [String] = []
        let symbolCfg = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        spinner.stopAnimating()
        statusIcon.isHidden = false
        progress.isHidden = true

        switch e.state {
        case .completed:
            meta.append(e.qualityLabel)
            if e.bytes > 0 { meta.append(OfflineFormat.bytes(e.bytes)) }
            if let d = e.video.duration, !d.isEmpty { meta.append(d) }
            if let r = PlaybackPositionStore.shared.resumePosition(for: e.id) {
                meta.append("Reprendre à \(OfflineFormat.time(r))")
            }
            statusIcon.image = UIImage(systemName: "play.circle.fill", withConfiguration: symbolCfg)
            statusIcon.tintColor = accent
        case .preparing:
            meta.append(e.note ?? "Préparation…")
            statusIcon.isHidden = true
            spinner.startAnimating()
        case .downloading:
            meta.append("\(OfflineFormat.percent(e.progress)) · \(e.qualityLabel)")
            if let note = e.note, !note.isEmpty { meta.append(note) }
            // V43.2 : vitesse + temps restant
            if let t = OfflineDownloadManager.shared.transferText(for: e.id) { meta.append(t) }
            progress.isHidden = false
            progress.setProgress(Float(e.progress), animated: true)
            progress.progressTintColor = accent
            statusIcon.image = UIImage(systemName: "pause.circle", withConfiguration: symbolCfg)
            statusIcon.tintColor = accent
        case .paused:
            meta.append("En pause · \(OfflineFormat.percent(e.progress))")
            progress.isHidden = false
            progress.setProgress(Float(e.progress), animated: false)
            progress.progressTintColor = .systemGray
            statusIcon.image = UIImage(systemName: "arrow.down.circle", withConfiguration: symbolCfg)
            statusIcon.tintColor = .systemGray
        case .failed:
            meta.append(e.errorMessage ?? "Échec du téléchargement")
            statusIcon.image = UIImage(systemName: "arrow.clockwise.circle.fill", withConfiguration: symbolCfg)
            statusIcon.tintColor = .systemRed
        }
        metaLabel.text = meta.joined(separator: " · ")
        metaLabel.textColor = e.state == .failed ? .systemRed : .secondaryLabel
    }
}
