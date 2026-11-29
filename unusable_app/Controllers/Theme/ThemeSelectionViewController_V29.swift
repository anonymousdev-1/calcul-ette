//
//  ThemeSelectionViewController_V29.swift
//  unusable_app
//
//  V29: Native HIG theme sheet — Auto / Clair / Sombre.
//

import UIKit

final class ThemeSelectionViewController_V29: UIViewController {
    var onSelect: ((ThemeManager.Mode) -> Void)?

    private let modes: [ThemeManager.Mode] = [.system, .light, .dark]
    private let titleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.text = "Apparence"
        l.font = .systemFont(ofSize: 22, weight: .bold)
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
    private let table = UITableView(frame: .zero, style: .insetGrouped)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            sheetPresentationController?.detents = [.medium()]
            sheetPresentationController?.prefersGrabberVisible = true
            sheetPresentationController?.preferredCornerRadius = 24
        }

        table.translatesAutoresizingMaskIntoConstraints = false
        table.dataSource = self
        table.delegate = self
        table.backgroundColor = .clear
        table.register(UITableViewCell.self, forCellReuseIdentifier: "ThemeCell")
        table.rowHeight = 56

        view.addSubview(titleLabel)
        view.addSubview(closeButton)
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
            table.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        closeButton.addTarget(self, action: #selector(closeTap), for: .touchUpInside)
    }

    @objc private func closeTap() {
        dismiss(animated: true)
    }

    private func display(for mode: ThemeManager.Mode) -> (String, String, String) {
        switch mode {
        case .system: return ("Auto", "Suit le réglage de l'appareil", "circle.lefthalf.filled")
        case .light: return ("Clair", "Toujours en mode clair", "sun.max")
        case .dark: return ("Sombre", "Toujours en mode sombre", "moon")
        }
    }
}

extension ThemeSelectionViewController_V29: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        modes.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "ThemeCell", for: indexPath)
        let mode = modes[indexPath.row]
        let info = display(for: mode)
        var config = cell.defaultContentConfiguration()
        config.text = info.0
        config.secondaryText = info.1
        config.image = UIImage(systemName: info.2)
        cell.contentConfiguration = config
        cell.accessoryType = ThemeManager.shared.mode == mode ? .checkmark : .none
        cell.tintColor = .systemOrange
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let mode = modes[indexPath.row]
        ThemeManager.shared.haptic()
        ThemeManager.shared.mode = mode
        onSelect?(mode)
        dismiss(animated: true)
    }
}
