//
//  ProfileCell_V36.swift
//  unusable_app
//
//  V35: High-sharpness native profile cell with trilinear avatar scaling,
//  subtle accent ring, clean fallback symbol, and reuse-safe cancellation.
//

import UIKit

final class ProfileCell: UICollectionViewCell {
    static let reuseID = "ProfileCell"

    private let containerView: UIView = {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.backgroundColor = .secondarySystemGroupedBackground
        v.layer.cornerRadius = 13
        v.layer.cornerCurve = .continuous
        v.layer.borderWidth = 0.5
        v.layer.borderColor = UIColor.separator.withAlphaComponent(0.28).cgColor
        v.clipsToBounds = true
        return v
    }()

    private let avatarView: UIImageView = {
        let iv = UIImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.backgroundColor = .tertiarySystemGroupedBackground
        iv.layer.borderWidth = 1.5
        iv.layer.borderColor = ThemeManager.shared.accentColor.withAlphaComponent(0.45).cgColor
        iv.layer.minificationFilter = .trilinear
        iv.layer.magnificationFilter = .linear
        return iv
    }()

    private let nameLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.numberOfLines = 2
        l.textAlignment = .center
        l.font = .systemFont(ofSize: 13, weight: .semibold)
        l.textColor = .label
        return l
    }()

    private let metaLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.numberOfLines = 1
        l.textAlignment = .center
        l.font = .systemFont(ofSize: 11, weight: .medium)
        l.textColor = .secondaryLabel
        return l
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.addSubview(containerView)
        containerView.addSubview(avatarView)
        containerView.addSubview(nameLabel)
        containerView.addSubview(metaLabel)

        NSLayoutConstraint.activate([
            containerView.topAnchor.constraint(equalTo: contentView.topAnchor),
            containerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            containerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            containerView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            avatarView.topAnchor.constraint(equalTo: containerView.topAnchor, constant: 10),
            avatarView.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
            avatarView.widthAnchor.constraint(equalTo: containerView.widthAnchor, multiplier: 0.68),
            avatarView.heightAnchor.constraint(equalTo: avatarView.widthAnchor),

            nameLabel.topAnchor.constraint(equalTo: avatarView.bottomAnchor, constant: 8),
            nameLabel.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 6),
            nameLabel.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -6),

            metaLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 3),
            metaLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),
            metaLabel.bottomAnchor.constraint(lessThanOrEqualTo: containerView.bottomAnchor, constant: -8)
        ])

        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        avatarView.layer.cornerRadius = avatarView.bounds.width / 2
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        avatarView.cancelImageLoad()
        avatarView.image = nil
        nameLabel.text = nil
        metaLabel.text = nil
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            containerView.backgroundColor = .secondarySystemGroupedBackground
            containerView.layer.borderColor = UIColor.separator.withAlphaComponent(0.28).cgColor
            avatarView.backgroundColor = .tertiarySystemGroupedBackground
            avatarView.layer.borderColor = ThemeManager.shared.accentColor.withAlphaComponent(0.45).cgColor
        }
    }

    func configure(with profile: ProfileResult, kind: ProfileKind) {
        avatarView.layer.borderColor = ThemeManager.shared.accentColor.withAlphaComponent(0.45).cgColor
        nameLabel.text = profile.name
        var meta: [String] = []
        if let c = profile.videoCountText, !c.isEmpty { meta.append(c) }
        if let v = profile.viewsText, !v.isEmpty { meta.append(v) }
        if meta.isEmpty { meta.append(kind.label) }
        metaLabel.text = meta.joined(separator: " · ")

        let symbolName = (kind == .channels) ? "tv.circle.fill" : "person.crop.circle.fill"
        let cfg = UIImage.SymbolConfiguration(pointSize: 34, weight: .regular)
        let placeholder = UIImage(systemName: symbolName, withConfiguration: cfg)?
            .withTintColor(ThemeManager.shared.accentColor.withAlphaComponent(0.75), renderingMode: .alwaysOriginal)

        if let raw = profile.avatarURL, !raw.isEmpty, let url = URL(string: raw) {
            avatarView.contentMode = .scaleAspectFill
            avatarView.setImage(with: url, placeholder: placeholder) { [weak self] img in
                self?.avatarView.contentMode = (img == nil) ? .center : .scaleAspectFill
            }
        } else {
            avatarView.cancelImageLoad()
            avatarView.contentMode = .center
            avatarView.image = placeholder
        }

        accessibilityLabel = profile.name
        accessibilityHint = kind.label
    }
}
