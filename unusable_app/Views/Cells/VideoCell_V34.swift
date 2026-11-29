//
//  VideoCell_V34.swift
//  unusable_app
//
//  V34: Native video cell with duration badge pill, clean meta formatting,
//  and reuse-safe image cancellation.
//

import UIKit

final class VideoCell: UICollectionViewCell {
    static let reuseID = "VideoCell"

    private let containerView: UIView = {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.backgroundColor = .secondarySystemGroupedBackground
        v.layer.cornerRadius = 12
        v.layer.cornerCurve = .continuous
        v.clipsToBounds = true
        return v
    }()

    private let thumbnailView: UIImageView = {
        let iv = UIImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.backgroundColor = .tertiarySystemGroupedBackground
        return iv
    }()

    private let durationBadge: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        l.textColor = .white
        l.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        l.textAlignment = .center
        l.layer.cornerRadius = 5
        l.layer.cornerCurve = .continuous
        l.clipsToBounds = true
        l.isHidden = true
        return l
    }()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.numberOfLines = 2
        l.font = .systemFont(ofSize: 13, weight: .semibold)
        l.textColor = .label
        return l
    }()

    private let metaLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.numberOfLines = 1
        l.font = .systemFont(ofSize: 11, weight: .regular)
        l.textColor = .secondaryLabel
        return l
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.addSubview(containerView)
        containerView.addSubview(thumbnailView)
        containerView.addSubview(durationBadge)
        containerView.addSubview(titleLabel)
        containerView.addSubview(metaLabel)

        NSLayoutConstraint.activate([
            containerView.topAnchor.constraint(equalTo: contentView.topAnchor),
            containerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            containerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            containerView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            thumbnailView.topAnchor.constraint(equalTo: containerView.topAnchor),
            thumbnailView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            thumbnailView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            thumbnailView.heightAnchor.constraint(equalTo: thumbnailView.widthAnchor, multiplier: 0.62),

            durationBadge.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor, constant: -6),
            durationBadge.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: -6),
            durationBadge.heightAnchor.constraint(equalToConstant: 19),

            titleLabel.topAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -8),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            metaLabel.bottomAnchor.constraint(lessThanOrEqualTo: containerView.bottomAnchor, constant: -8)
        ])

        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnailView.cancelImageLoad()
        thumbnailView.image = nil
        durationBadge.isHidden = true
        durationBadge.text = nil
        titleLabel.text = nil
        metaLabel.text = nil
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            containerView.backgroundColor = .secondarySystemGroupedBackground
            thumbnailView.backgroundColor = .tertiarySystemGroupedBackground
        }
    }

    func configure(with video: Video) {
        titleLabel.text = video.title ?? "Vidéo"

        if let duration = video.duration?.trimmingCharacters(in: .whitespacesAndNewlines), !duration.isEmpty {
            durationBadge.text = "  \(duration)  "
            durationBadge.isHidden = false
        } else {
            durationBadge.isHidden = true
        }

        var meta: [String] = []
        if let views = video.views, views > 0 {
            if views >= 1_000_000 {
                meta.append(String(format: "%.1f M vues", Double(views) / 1_000_000))
            } else if views >= 1_000 {
                meta.append(String(format: "%.0f k vues", Double(views) / 1_000))
            } else {
                meta.append("\(views) vues")
            }
        }
        if let rating = video.rating, rating > 0 {
            meta.append(String(format: "%.0f%%", rating))
        }
        if meta.isEmpty, let duration = video.duration, !duration.isEmpty {
            meta.append(duration)
        }
        metaLabel.text = meta.joined(separator: " · ")

        let placeholder = UIImage(systemName: "play.rectangle.fill")?.withTintColor(.tertiaryLabel, renderingMode: .alwaysOriginal)
        var candidates: [String] = [video.thumb, video.default_thumb].compactMap { $0 }
        candidates.append(contentsOf: (video.thumbs ?? []).compactMap { $0.src })
        let urls = candidates.compactMap { URL(string: $0) }
        thumbnailView.contentMode = urls.isEmpty ? .center : .scaleAspectFill
        thumbnailView.setImage(with: urls, placeholder: placeholder) { [weak self] img in
            self?.thumbnailView.contentMode = (img == nil) ? .center : .scaleAspectFill
        }

        accessibilityLabel = video.title ?? "Vidéo"
        if let duration = video.duration { accessibilityValue = "Durée \(duration)" }
    }
}
