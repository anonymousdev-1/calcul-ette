//
//  PlaylistPickerViewController_V33.swift
//  unusable_app
//
//  V33: Native "add to playlist" sheet — resolves username automatically
//  even when the user signed in with an email address.
//

import UIKit

typealias PlaylistPickerViewController_V29 = PlaylistPickerViewController_V33

final class PlaylistPickerViewController_V33: UIViewController {
    var video: Video!

    private var playlists: [AccountPlaylist] = []
    private var isAdding = false

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.text = "Ajouter à une playlist"
        l.font = .systemFont(ofSize: 20, weight: .bold)
        l.adjustsFontForContentSizeCategory = true
        l.textColor = .label
        return l
    }()

    private let closeButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        var cfg = UIButton.Configuration.filled()
        cfg.image = UIImage(systemName: "xmark")
        cfg.baseBackgroundColor = .secondarySystemBackground
        cfg.baseForegroundColor = .label
        cfg.cornerStyle = .capsule
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        b.configuration = cfg
        b.accessibilityLabel = "Fermer"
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
        l.text = "Chargement des playlists…"
        return l
    }()

    private let table = UITableView(frame: .zero, style: .insetGrouped)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            sheetPresentationController?.detents = [.medium(), .large()]
            sheetPresentationController?.prefersGrabberVisible = true
            sheetPresentationController?.preferredCornerRadius = 24
        }

        table.translatesAutoresizingMaskIntoConstraints = false
        table.dataSource = self
        table.delegate = self
        table.backgroundColor = .clear
        table.register(UITableViewCell.self, forCellReuseIdentifier: "PlaylistPickerCell")
        table.rowHeight = 56

        view.addSubview(titleLabel)
        view.addSubview(closeButton)
        view.addSubview(statusLabel)
        view.addSubview(table)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -12),

            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            closeButton.widthAnchor.constraint(equalToConstant: 40),
            closeButton.heightAnchor.constraint(equalToConstant: 40),

            table.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            table.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            table.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            statusLabel.centerXAnchor.constraint(equalTo: table.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: table.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])

        closeButton.addTarget(self, action: #selector(closeTap), for: .touchUpInside)
        loadPlaylists()
    }

    @objc private func closeTap() {
        dismiss(animated: true)
    }

    private func loadPlaylists() {
        guard AccountSession.shared.isLoggedIn else {
            statusLabel.text = "Connecte-toi pour accéder à tes playlists."
            return
        }
        Task { [weak self] in
            guard let self = self else { return }
            let username = await ModernAPIService.shared.ensureUsername()
            guard !username.isEmpty else {
                await MainActor.run {
                    self.statusLabel.isHidden = false
                    self.statusLabel.text = "Nom de compte indisponible. Connecte-toi à nouveau."
                }
                return
            }
            do {
                let loaded = try await ModernAPIService.shared.accountPlaylists(username: username, page: 1)
                    .filter { Int($0.id) != nil }
                await MainActor.run {
                    self.playlists = loaded
                    self.statusLabel.isHidden = !loaded.isEmpty
                    self.statusLabel.text = loaded.isEmpty ? "Aucune playlist personnalisée sur ce compte." : nil
                    self.table.reloadData()
                }
            } catch {
                await MainActor.run {
                    self.statusLabel.isHidden = false
                    self.statusLabel.text = error.localizedDescription
                }
            }
        }
    }

    private func add(to playlist: AccountPlaylist) {
        guard !isAdding else { return }
        isAdding = true
        table.isUserInteractionEnabled = false
        statusLabel.isHidden = false
        statusLabel.text = "Ajout en cours…"

        Task { [weak self] in
            guard let self = self else { return }
            let result = await ModernAPIService.shared.addVideoToPlaylist(playlistID: playlist.id,
                                                                          viewKey: self.video.videoID)
            await MainActor.run {
                self.isAdding = false
                self.table.isUserInteractionEnabled = true
                if result.ok {
                    ThemeManager.shared.haptic(.medium)
                    self.dismiss(animated: true)
                } else {
                    self.statusLabel.text = "Ajout impossible : \(result.message)"
                }
            }
        }
    }
}

extension PlaylistPickerViewController_V33: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        playlists.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "PlaylistPickerCell", for: indexPath)
        let playlist = playlists[indexPath.row]
        var config = cell.defaultContentConfiguration()
        config.text = playlist.title
        config.secondaryText = "\(playlist.videoCount) vidéo\(playlist.videoCount > 1 ? "s" : "")"
        config.image = UIImage(systemName: "list.bullet.rectangle")
        cell.contentConfiguration = config
        cell.tintColor = .systemOrange
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        add(to: playlists[indexPath.row])
    }
}
