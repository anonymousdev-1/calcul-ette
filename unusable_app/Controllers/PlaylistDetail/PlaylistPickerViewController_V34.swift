//
//  PlaylistPickerViewController_V34.swift
//  unusable_app
//
//  V34: Native sheet to add a video to Watch Later, any existing playlist
//  (public or private), or create a brand-new playlist in 1 tap.
//

import UIKit

final class PlaylistPickerViewController_V34: UIViewController {
    var video: Video!
    var onCompleted: ((String) -> Void)?

    private let headerBar = UIView()
    private let titleLabel = UILabel()
    private let newButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let statusLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)

    private var playlists: [AccountPlaylist] = []
    private var busy = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        setupHeader()
        setupTable()
        setupStatus()
        loadPlaylists()
    }

    private func setupHeader() {
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        headerBar.backgroundColor = .secondarySystemGroupedBackground
        view.addSubview(headerBar)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 18, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.text = "Ajouter à une playlist"

        var newCfg = UIButton.Configuration.tinted()
        newCfg.title = "Nouvelle"
        newCfg.image = UIImage(systemName: "plus")
        newCfg.imagePadding = 4
        newCfg.buttonSize = .small
        newCfg.cornerStyle = .capsule
        newCfg.baseForegroundColor = .systemOrange
        newCfg.baseBackgroundColor = .systemOrange
        newButton.configuration = newCfg
        newButton.translatesAutoresizingMaskIntoConstraints = false
        newButton.addTarget(self, action: #selector(onCreatePlaylistTap), for: .touchUpInside)

        var closeCfg = UIButton.Configuration.filled()
        closeCfg.image = UIImage(systemName: "xmark")
        closeCfg.baseBackgroundColor = .tertiarySystemBackground
        closeCfg.baseForegroundColor = .label
        closeCfg.cornerStyle = .capsule
        closeCfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)
        closeButton.configuration = closeCfg
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.accessibilityLabel = "Fermer"
        closeButton.addTarget(self, action: #selector(onClose), for: .touchUpInside)

        headerBar.addSubview(titleLabel)
        headerBar.addSubview(newButton)
        headerBar.addSubview(closeButton)

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 18),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: newButton.leadingAnchor, constant: -8),
            titleLabel.topAnchor.constraint(equalTo: headerBar.topAnchor, constant: 16),
            titleLabel.bottomAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: -16),

            closeButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -14),
            closeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 34),
            closeButton.heightAnchor.constraint(equalToConstant: 34),

            newButton.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -8),
            newButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor)
        ])
    }

    private func setupTable() {
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(PickerPlaylistCell.self, forCellReuseIdentifier: PickerPlaylistCell.reuseID)
        tableView.rowHeight = 66
        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func setupStatus() {
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.hidesWhenStopped = true
        view.addSubview(spinner)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .preferredFont(forTextStyle: .subheadline)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = .secondaryLabel
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.isHidden = true
        view.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: tableView.centerYAnchor, constant: -18),

            statusLabel.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 10),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])
    }

    private func loadPlaylists() {
        spinner.startAnimating()
        statusLabel.text = "Chargement de vos playlists…"
        statusLabel.isHidden = false

        Task { [weak self] in
            guard let self = self else { return }
            let username = await ModernAPIService.shared.ensureUsername()
            do {
                let found = try await ModernAPIService.shared.accountPlaylists(username: username, page: 1)
                await MainActor.run {
                    self.spinner.stopAnimating()
                    var items = found
                    // Always offer "À regarder plus tard" at the top even if empty on the account!
                    if !items.contains(where: { $0.id.lowercased() == "watchlater" }) {
                        items.insert(AccountPlaylist(
                            id: "watchlater",
                            title: "À regarder plus tard",
                            thumbURL: nil,
                            videoCount: 0,
                            url: "\(AccountSession.shared.activeBaseURL)/playlist/watchlater"
                        ), at: 0)
                    }
                    // Keep Watch Later + numeric user playlists
                    self.playlists = items.filter {
                        $0.id.lowercased() == "watchlater" || Int($0.id) != nil
                    }
                    self.tableView.reloadData()
                    self.statusLabel.isHidden = !self.playlists.isEmpty
                }
            } catch {
                await MainActor.run {
                    self.spinner.stopAnimating()
                    self.statusLabel.text = error.localizedDescription
                    self.statusLabel.isHidden = false
                }
            }
        }
    }

    @objc private func onCreatePlaylistTap() {
        guard !busy else { return }
        ThemeManager.shared.haptic()
        let alert = UIAlertController(
            title: "Nouvelle playlist",
            message: "Créez une playlist privée et ajoutez-y cette vidéo.",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = "Nom de la playlist"
            tf.autocapitalizationType = .sentences
        }
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Créer (Privée)", style: .default) { [weak self] _ in
            self?.createAndAdd(title: alert.textFields?.first?.text ?? "", isPrivate: true)
        })
        alert.addAction(UIAlertAction(title: "Créer (Publique)", style: .default) { [weak self] _ in
            self?.createAndAdd(title: alert.textFields?.first?.text ?? "", isPrivate: false)
        })
        present(alert, animated: true)
    }

    private func createAndAdd(title: String, isPrivate: Bool) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        busy = true
        newButton.isEnabled = false
        spinner.startAnimating()
        let viewKey = video.videoID

        Task { [weak self] in
            let res = await ModernAPIService.shared.createPlaylistAndAddVideo(title: trimmed, isPrivate: isPrivate, viewKey: viewKey)
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.busy = false
                self.newButton.isEnabled = true
                self.spinner.stopAnimating()
                if res.ok {
                    ThemeManager.shared.haptic(.medium)
                    let cb = self.onCompleted
                    self.dismiss(animated: true) {
                        cb?("Ajouté à « \(trimmed) »")
                    }
                } else {
                    let errAlert = UIAlertController(title: "Création impossible", message: res.message, preferredStyle: .alert)
                    errAlert.addAction(UIAlertAction(title: "OK", style: .cancel))
                    self.present(errAlert, animated: true)
                }
            }
        }
    }

    @objc private func onClose() {
        ThemeManager.shared.haptic()
        dismiss(animated: true)
    }
}

extension PlaylistPickerViewController_V34: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        playlists.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: PickerPlaylistCell.reuseID, for: indexPath) as! PickerPlaylistCell
        cell.configure(with: playlists[indexPath.row])
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !busy else { return }
        busy = true
        ThemeManager.shared.haptic(.medium)

        let chosen = playlists[indexPath.row]
        let viewKey = video.videoID
        if let cell = tableView.cellForRow(at: indexPath) as? PickerPlaylistCell {
            cell.setLoading(true)
        }

        Task { [weak self] in
            let result = await ModernAPIService.shared.addVideoToPlaylist(playlistID: chosen.id, viewKey: viewKey)
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.busy = false
                if let cell = tableView.cellForRow(at: indexPath) as? PickerPlaylistCell {
                    cell.setLoading(false)
                }
                let message = result.ok
                    ? (chosen.id.lowercased() == "watchlater" ? result.message : "Ajouté à « \(chosen.title) »")
                    : "Échec : \(result.message)"
                let callback = self.onCompleted
                if result.ok {
                    self.dismiss(animated: true) {
                        callback?(message)
                    }
                } else {
                    let alert = UIAlertController(title: "Ajout impossible", message: result.message, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "OK", style: .cancel))
                    self.present(alert, animated: true)
                }
            }
        }
    }
}

private final class PickerPlaylistCell: UITableViewCell {
    static let reuseID = "PickerPlaylistCell"

    private let thumbView = UIImageView()
    private let nameLabel = UILabel()
    private let subLabel = UILabel()
    private let plusIcon = UIImageView(image: UIImage(systemName: "plus.circle.fill"))
    private let rowSpinner = UIActivityIndicatorView(style: .medium)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .secondarySystemGroupedBackground

        thumbView.translatesAutoresizingMaskIntoConstraints = false
        thumbView.contentMode = .scaleAspectFill
        thumbView.clipsToBounds = true
        thumbView.layer.cornerRadius = 8
        thumbView.backgroundColor = .tertiarySystemGroupedBackground

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .preferredFont(forTextStyle: .body)
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 1

        subLabel.translatesAutoresizingMaskIntoConstraints = false
        subLabel.font = .preferredFont(forTextStyle: .caption1)
        subLabel.adjustsFontForContentSizeCategory = true
        subLabel.textColor = .secondaryLabel

        plusIcon.translatesAutoresizingMaskIntoConstraints = false
        plusIcon.tintColor = .systemOrange
        plusIcon.contentMode = .scaleAspectFit

        rowSpinner.translatesAutoresizingMaskIntoConstraints = false
        rowSpinner.hidesWhenStopped = true

        contentView.addSubview(thumbView)
        contentView.addSubview(nameLabel)
        contentView.addSubview(subLabel)
        contentView.addSubview(plusIcon)
        contentView.addSubview(rowSpinner)

        NSLayoutConstraint.activate([
            thumbView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            thumbView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            thumbView.widthAnchor.constraint(equalToConstant: 48),
            thumbView.heightAnchor.constraint(equalToConstant: 48),

            nameLabel.leadingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: 12),
            nameLabel.trailingAnchor.constraint(equalTo: plusIcon.leadingAnchor, constant: -10),
            nameLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 13),

            subLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            subLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 3),

            plusIcon.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            plusIcon.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            plusIcon.widthAnchor.constraint(equalToConstant: 24),
            plusIcon.heightAnchor.constraint(equalToConstant: 24),

            rowSpinner.centerXAnchor.constraint(equalTo: plusIcon.centerXAnchor),
            rowSpinner.centerYAnchor.constraint(equalTo: plusIcon.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbView.cancelImageLoad()
        thumbView.image = nil
        setLoading(false)
    }

    func configure(with p: AccountPlaylist) {
        nameLabel.text = p.title
        if p.id.lowercased() == "watchlater" && p.videoCount == 0 {
            subLabel.text = "Playlist rapide du compte"
        } else {
            subLabel.text = "\(p.videoCount) vidéo\(p.videoCount > 1 ? "s" : "")"
        }
        let iconName = p.id.lowercased() == "watchlater" ? "clock.fill" : "music.note.list"
        let placeholder = UIImage(systemName: iconName)?
            .withTintColor(.systemOrange, renderingMode: .alwaysOriginal)

        if let raw = p.thumbURL, !raw.isEmpty, let url = URL(string: raw) {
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

    func setLoading(_ loading: Bool) {
        plusIcon.isHidden = loading
        if loading { rowSpinner.startAnimating() } else { rowSpinner.stopAnimating() }
    }
}
