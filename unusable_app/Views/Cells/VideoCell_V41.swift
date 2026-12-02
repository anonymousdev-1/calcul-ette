//
//  VideoCell_V41.swift
//  unusable_app
//
//  V41 (bêta) : barre de progression rouge sous la miniature (déjà regardé, façon YouTube)
//  + pastille « hors ligne » quand la vidéo est téléchargée.
//
//  V35: Cinema-grade 16:9 native video cell with trilinear Retina filtering,
//  bottom scrim gradient, crisp duration & rating pills, ranked high-res URL
//  selection, subtle hairline border, and reuse-safe image cancellation.
//

import UIKit

/// Barre de progression fine (vidéo déjà commencée).
final class ThumbProgressBar: UIView {
    var fraction: CGFloat = 0 { didSet { setNeedsLayout() } }
    private let fill = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        backgroundColor = UIColor.white.withAlphaComponent(0.35)
        fill.backgroundColor = .systemRed
        addSubview(fill)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let f = max(0, min(1, fraction))
        fill.frame = CGRect(x: 0, y: 0, width: bounds.width * f, height: bounds.height)
    }
}

final class VideoCell: UICollectionViewCell {
    static let reuseID = "VideoCell"

    private let progressBar = ThumbProgressBar()
    private let offlineBadge: UIView = {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        v.layer.cornerRadius = 11
        v.isHidden = true
        let icon = UIImageView(image: UIImage(systemName: "arrow.down.circle.fill",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)))
        icon.tintColor = .systemGreen
        icon.translatesAutoresizingMaskIntoConstraints = false
        let l = UILabel()
        l.text = "Hors ligne"
        l.font = .systemFont(ofSize: 10, weight: .bold)
        l.textColor = .white
        l.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(icon)
        v.addSubview(l)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 6),
            icon.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            l.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 4),
            l.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -8),
            l.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            v.heightAnchor.constraint(equalToConstant: 22)
        ])
        return v
    }()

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

    private let thumbnailView: UIImageView = {
        let iv = UIImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.backgroundColor = .tertiarySystemGroupedBackground
        iv.layer.minificationFilter = .trilinear
        iv.layer.magnificationFilter = .linear
        return iv
    }()

    private let scrimView: UIView = {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.isUserInteractionEnabled = false
        return v
    }()

    private let scrimGradient: CAGradientLayer = {
        let g = CAGradientLayer()
        g.colors = [
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.52).cgColor
        ]
        g.locations = [0.0, 1.0]
        return g
    }()

    private let durationBadge: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        l.textColor = .white
        l.backgroundColor = UIColor.black.withAlphaComponent(0.76)
        l.textAlignment = .center
        l.layer.cornerRadius = 5
        l.layer.cornerCurve = .continuous
        l.clipsToBounds = true
        l.isHidden = true
        return l
    }()

    private let ratingBadge: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        l.textColor = .white
        l.backgroundColor = ThemeManager.shared.accentColor.withAlphaComponent(0.86)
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
        l.font = .systemFont(ofSize: 11, weight: .medium)
        l.textColor = .secondaryLabel
        return l
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.addSubview(containerView)
        containerView.addSubview(thumbnailView)
        scrimView.layer.addSublayer(scrimGradient)
        containerView.addSubview(scrimView)
        containerView.addSubview(durationBadge)
        containerView.addSubview(ratingBadge)
        containerView.addSubview(titleLabel)
        containerView.addSubview(metaLabel)
        containerView.addSubview(progressBar)
        containerView.addSubview(offlineBadge)

        NSLayoutConstraint.activate([
            containerView.topAnchor.constraint(equalTo: contentView.topAnchor),
            containerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            containerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            containerView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            // True 16:9 widescreen aspect ratio (eliminates 4:3 letterbox bars)
            thumbnailView.topAnchor.constraint(equalTo: containerView.topAnchor),
            thumbnailView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            thumbnailView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            thumbnailView.heightAnchor.constraint(equalTo: thumbnailView.widthAnchor, multiplier: 9.0 / 16.0),

            scrimView.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor),
            scrimView.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor),
            scrimView.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor),
            scrimView.heightAnchor.constraint(equalTo: thumbnailView.heightAnchor, multiplier: 0.42),

            durationBadge.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor, constant: -6),
            durationBadge.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: -6),
            durationBadge.heightAnchor.constraint(equalToConstant: 19),

            ratingBadge.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor, constant: 6),
            ratingBadge.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: -6),
            ratingBadge.heightAnchor.constraint(equalToConstant: 18),

            progressBar.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor),
            progressBar.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor),
            progressBar.heightAnchor.constraint(equalToConstant: 3),

            offlineBadge.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor, constant: 6),
            offlineBadge.topAnchor.constraint(equalTo: thumbnailView.topAnchor, constant: 6),

            titleLabel.topAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: 7),
            titleLabel.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 9),
            titleLabel.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -9),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            metaLabel.bottomAnchor.constraint(lessThanOrEqualTo: containerView.bottomAnchor, constant: -7)
        ])

        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrimGradient.frame = scrimView.bounds
        CATransaction.commit()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnailView.cancelImageLoad()
        thumbnailView.image = nil
        durationBadge.isHidden = true
        durationBadge.text = nil
        ratingBadge.isHidden = true
        ratingBadge.text = nil
        titleLabel.text = nil
        metaLabel.text = nil
        progressBar.isHidden = true
        offlineBadge.isHidden = true
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            containerView.backgroundColor = .secondarySystemGroupedBackground
            containerView.layer.borderColor = UIColor.separator.withAlphaComponent(0.28).cgColor
            thumbnailView.backgroundColor = .tertiarySystemGroupedBackground
        }
    }

    func configure(with video: Video) {
        ratingBadge.backgroundColor = ThemeManager.shared.accentColor.withAlphaComponent(0.88)
        TitleTranslator.shared.apply(video.title ?? "Vidéo", to: titleLabel)

        if let duration = video.duration?.trimmingCharacters(in: .whitespacesAndNewlines), !duration.isEmpty {
            durationBadge.text = "  \(duration)  "
            durationBadge.isHidden = false
        } else {
            durationBadge.isHidden = true
        }

        if let rating = video.rating, rating >= 70 {
            ratingBadge.text = String(format: " %.0f%% ", rating)
            ratingBadge.isHidden = false
        } else {
            ratingBadge.isHidden = true
        }

        var meta: [String] = []
        if let uploader = video.pornstars?.first?.pornstar_name, !uploader.isEmpty {
            meta.append(uploader)
        }
        if let views = video.views, views > 0 {
            if views >= 1_000_000 {
                meta.append(String(format: "%.1f M vues", Double(views) / 1_000_000))
            } else if views >= 1_000 {
                meta.append(String(format: "%.0f k vues", Double(views) / 1_000))
            } else {
                meta.append("\(views) vues")
            }
        }
        if meta.isEmpty, let rating = video.rating, rating > 0 {
            meta.append(String(format: "%.0f%%", rating))
        }
        if meta.isEmpty, let duration = video.duration, !duration.isEmpty {
            meta.append(duration)
        }
        metaLabel.text = meta.joined(separator: " · ")

        let cfg = UIImage.SymbolConfiguration(pointSize: 24, weight: .regular)
        let placeholder = UIImage(systemName: "play.rectangle.fill", withConfiguration: cfg)?
            .withTintColor(.tertiaryLabel, renderingMode: .alwaysOriginal)

        let urls = Self.rankedThumbnailURLs(for: video)
        scrimView.isHidden = urls.isEmpty
        thumbnailView.contentMode = urls.isEmpty ? .center : .scaleAspectFill
        thumbnailView.setImage(with: urls, placeholder: placeholder) { [weak self] img in
            guard let self = self else { return }
            self.thumbnailView.contentMode = (img == nil) ? .center : .scaleAspectFill
            self.scrimView.isHidden = (img == nil)
        }

        accessibilityLabel = video.title ?? "Vidéo"
        if let duration = video.duration { accessibilityValue = "Durée \(duration)" }

        // V41 : progression & hors ligne
        if let f = PlaybackPositionStore.shared.fraction(for: video.videoID) {
            progressBar.fraction = CGFloat(f)
            progressBar.isHidden = false
            // Évite que la barre chevauche les pastilles
            ratingBadge.transform = CGAffineTransform(translationX: 0, y: -3)
            durationBadge.transform = CGAffineTransform(translationX: 0, y: -3)
        } else {
            progressBar.isHidden = true
            ratingBadge.transform = .identity
            durationBadge.transform = .identity
        }
        offlineBadge.isHidden = !OfflineDownloadManager.shared.isDownloaded(video.videoID)
        if !offlineBadge.isHidden {
            if let local = OfflineDownloadManager.shared.localThumbnail(for: video.videoID), urls.isEmpty {
                thumbnailView.image = local
                thumbnailView.contentMode = .scaleAspectFill
            }
        }
    }

    static func rankedThumbnailURLs(for video: Video) -> [URL] {
        var rawCandidates: [String] = []
        for s in [video.thumb, video.default_thumb].compactMap({ $0 }) where !s.isEmpty {
            if !rawCandidates.contains(s) { rawCandidates.append(s) }
        }
        for t in (video.thumbs ?? []) {
            if let s = t.src, !s.isEmpty, !rawCandidates.contains(s) {
                rawCandidates.append(s)
            }
        }
        let sorted = rawCandidates.sorted {
            HtmlParserService.scoreThumbnailURL($0) > HtmlParserService.scoreThumbnailURL($1)
        }
        return sorted.compactMap { URL(string: $0) }
    }

    /// Computes exact card height for a given card width (16:9 thumbnail + 64pt 2-line title & meta).
    static func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        ceil(width * (9.0 / 16.0) + 64.0)
    }
}
