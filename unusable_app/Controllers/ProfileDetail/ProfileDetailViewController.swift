//
//  ProfileDetailViewController.swift
//  unusable_app
//
//  V28: Native profile detail - zero dependencies
//  Header + straight-only videos, subscribe through the site when needed.
//

import UIKit

final class ProfileDetailViewController: UIViewController {
    var profile: ProfileResult!
    var kind: ProfileKind = .pornstars

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private let closeButton = UIButton(type: .system)
    private let refreshControl = UIRefreshControl()
    private let statusLabel = UILabel()

    private var videos: [Video] = []
    private var page = 1
    private var loading = false
    private var lastPage = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            sheetPresentationController?.detents = [.large()]
            sheetPresentationController?.prefersGrabberVisible = true
            sheetPresentationController?.preferredCornerRadius = 24
        }
        setupCollectionView()
        setupCloseButton()
        loadVideos(reset: true)
    }

    // MARK: - Layout

    private func setupCollectionView() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)
        collectionView.register(ProfileHeaderCell.self, forCellWithReuseIdentifier: ProfileHeaderCell.reuseID)
        collectionView.register(SectionHeaderView.self,
                                forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                                withReuseIdentifier: SectionHeaderView.reuseID)
        collectionView.contentInsetAdjustmentBehavior = .automatic
        collectionView.contentInset.top = 48

        refreshControl.tintColor = .systemOrange
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        view.addSubview(statusLabel)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.font = .preferredFont(forTextStyle: .body)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = .secondaryLabel
        statusLabel.isHidden = true
        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])

        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { [weak self] cv, ip, id in
            guard let self = self else { return nil }
            if ip.section == 0 {
                let cell = cv.dequeueReusableCell(withReuseIdentifier: ProfileHeaderCell.reuseID, for: ip) as! ProfileHeaderCell
                cell.configure(profile: self.profile, kind: self.kind)
                cell.onSubscribe = { [weak self] in self?.openProfilePage() }
                cell.onSite = { [weak self] in self?.openProfilePage() }
                return cell
            }
            let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
            if let video = self.videos.first(where: { $0.videoID == id }) { cell.configure(with: video) }
            return cell
        }

        dataSource.supplementaryViewProvider = { [weak self] cv, kind, ip in
            guard let self = self, kind == UICollectionView.elementKindSectionHeader, ip.section == 1 else { return nil }
            let header = cv.dequeueReusableSupplementaryView(ofKind: kind,
                                                             withReuseIdentifier: SectionHeaderView.reuseID,
                                                             for: ip) as! SectionHeaderView
            header.configure("Vidéos")
            return header
        }

        applySnapshot()
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { section, _ in
            if section == 0 {
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                    heightDimension: .estimated(300)))
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                                 heightDimension: .estimated(300)),
                                                               subitems: [item])
                let s = NSCollectionLayoutSection(group: group)
                s.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0)
                return s
            }

            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(0.5),
                                                                heightDimension: .fractionalHeight(1)))
            item.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6)
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                             heightDimension: .absolute(232)),
                                                           subitems: [item, item])
            let s = NSCollectionLayoutSection(group: group)
            s.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 10, bottom: 32, trailing: 10)
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(40)),
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .topLeading)
            s.boundarySupplementaryItems = [header]
            return s
        }
    }

    private func setupCloseButton() {
        var cfg = UIButton.Configuration.filled()
        cfg.image = UIImage(systemName: "xmark")
        cfg.baseBackgroundColor = UIColor.secondarySystemBackground
        cfg.baseForegroundColor = .label
        cfg.cornerStyle = .capsule
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        closeButton.configuration = cfg
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.accessibilityLabel = "Fermer"
        closeButton.addTarget(self, action: #selector(onCloseTap), for: .touchUpInside)
        view.addSubview(closeButton)
        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            closeButton.widthAnchor.constraint(equalToConstant: 40),
            closeButton.heightAnchor.constraint(equalToConstant: 40)
        ])
    }

    // MARK: - Data

    private func applySnapshot() {
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0, 1])
        snap.appendItems(["profile-header"], toSection: 0)
        snap.appendItems(videos.map { $0.videoID }, toSection: 1)
        dataSource.apply(snap, animatingDifferences: false)

        if videos.isEmpty && !loading {
            statusLabel.text = "Aucune vidéo trouvée."
            statusLabel.isHidden = false
        } else {
            statusLabel.isHidden = true
        }
    }

    private func loadVideos(reset: Bool) {
        guard !loading else { return }
        if reset {
            page = 1
            videos = []
            lastPage = false
        }
        loading = true
        statusLabel.isHidden = true
        let pg = page
        let name = profile.name

        Task { [weak self] in
            guard let self = self else { return }
            do {
                let found = try await ModernAPIService.shared.profileVideos(name: name, page: pg)
                await MainActor.run {
                    self.loading = false
                    self.refreshControl.endRefreshing()
                    let known = Set(self.videos.map { $0.videoID })
                    self.videos.append(contentsOf: found.filter { !known.contains($0.videoID) })
                    self.lastPage = found.count < 20
                    self.applySnapshot()
                }
            } catch {
                await MainActor.run {
                    self.loading = false
                    self.refreshControl.endRefreshing()
                    self.statusLabel.text = error.localizedDescription
                    self.statusLabel.isHidden = false
                }
            }
        }
    }

    private func openProfilePage() {
        ThemeManager.shared.haptic()
        guard let url = URL(string: profile.path) else { return }
        let web = WebViewController()
        web.url = url.absoluteString
        web.titleText = profile.name
        web.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            web.sheetPresentationController?.detents = [.large()]
            web.sheetPresentationController?.prefersGrabberVisible = true
        }
        present(web, animated: true)
    }

    @objc private func onCloseTap() {
        ThemeManager.shared.haptic()
        dismiss(animated: true)
    }

    @objc private func onRefresh() {
        loadVideos(reset: true)
    }
}

extension ProfileDetailViewController: UICollectionViewDelegate {
    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        guard ip.section == 1, ip.item < videos.count else { return }
        ThemeManager.shared.haptic()
        let detail = VideoDetailViewController()
        detail.video = videos[ip.item]
        detail.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            detail.sheetPresentationController?.detents = [.large()]
            detail.sheetPresentationController?.prefersGrabberVisible = true
            detail.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(detail, animated: true)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        guard !loading, !lastPage, !videos.isEmpty else { return }
        let threshold = scrollView.contentSize.height - scrollView.bounds.height - 320
        if scrollView.contentOffset.y > threshold {
            page += 1
            loadVideos(reset: false)
        }
    }
}

// MARK: - Header cell

final class ProfileHeaderCell: UICollectionViewCell {
    static let reuseID = "ProfileHeaderCell"

    var onSubscribe: (() -> Void)?
    var onSite: (() -> Void)?

    private let avatarView = UIImageView()
    private let nameLabel = UILabel()
    private let metaLabel = UILabel()
    private let subscribeButton = UIButton(type: .system)
    private let siteButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.contentMode = .scaleAspectFill
        avatarView.clipsToBounds = true
        avatarView.backgroundColor = .tertiarySystemGroupedBackground
        avatarView.layer.cornerRadius = 50

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .systemFont(ofSize: 24, weight: .bold)
        nameLabel.numberOfLines = 0
        nameLabel.textAlignment = .center
        nameLabel.textColor = .label
        nameLabel.adjustsFontForContentSizeCategory = true

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = .preferredFont(forTextStyle: .footnote)
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.numberOfLines = 0
        metaLabel.textAlignment = .center
        metaLabel.textColor = .secondaryLabel

        var cfg = UIButton.Configuration.filled()
        cfg.title = "S'abonner"
        cfg.image = UIImage(systemName: "plus")
        cfg.imagePadding = 8
        cfg.buttonSize = .large
        cfg.cornerStyle = .large
        cfg.baseBackgroundColor = .systemOrange
        cfg.baseForegroundColor = .white
        subscribeButton.configuration = cfg
        subscribeButton.translatesAutoresizingMaskIntoConstraints = false
        subscribeButton.addTarget(self, action: #selector(onSubscribeTap), for: .touchUpInside)

        var cfg2 = UIButton.Configuration.bordered()
        cfg2.title = "Voir sur le site"
        cfg2.image = UIImage(systemName: "safari")
        cfg2.imagePadding = 8
        cfg2.buttonSize = .medium
        cfg2.cornerStyle = .medium
        cfg2.baseForegroundColor = .systemOrange
        siteButton.configuration = cfg2
        siteButton.translatesAutoresizingMaskIntoConstraints = false
        siteButton.addTarget(self, action: #selector(onSiteTap), for: .touchUpInside)

        contentView.addSubview(avatarView)
        contentView.addSubview(nameLabel)
        contentView.addSubview(metaLabel)
        contentView.addSubview(subscribeButton)
        contentView.addSubview(siteButton)

        NSLayoutConstraint.activate([
            avatarView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 24),
            avatarView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 100),
            avatarView.heightAnchor.constraint(equalToConstant: 100),

            nameLabel.topAnchor.constraint(equalTo: avatarView.bottomAnchor, constant: 14),
            nameLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),

            metaLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 6),
            metaLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),

            subscribeButton.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 18),
            subscribeButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            subscribeButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            subscribeButton.heightAnchor.constraint(equalToConstant: 50),

            siteButton.topAnchor.constraint(equalTo: subscribeButton.bottomAnchor, constant: 10),
            siteButton.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            siteButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        avatarView.image = nil
    }

    func configure(profile: ProfileResult, kind: ProfileKind) {
        nameLabel.text = profile.name
        var meta: [String] = []
        if let c = profile.videoCountText, !c.isEmpty { meta.append(c) }
        if let v = profile.viewsText, !v.isEmpty { meta.append(v) }
        meta.append(kind.label)
        metaLabel.text = meta.joined(separator: " · ")
        if let url = URL(string: profile.avatarURL ?? "") {
            avatarView.setImage(with: url)
        }
        subscribeButton.isHidden = kind == .models
    }

    @objc private func onSubscribeTap() { onSubscribe?() }
    @objc private func onSiteTap() { onSite?() }
}
