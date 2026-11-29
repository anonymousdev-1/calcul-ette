//
//  ProfileDetailViewController.swift
//  unusable_app
//
//  V28: Native Profile Detail - zero dependencies
//

import UIKit

final class ProfileDetailViewController: UIViewController {
    var profile: ProfileResult!
    var kind: ProfileKind = .pornstars
    
    private let scrollView = UIScrollView()
    private let contentView = UIView()
    private let avatarView = UIImageView()
    private let nameLabel = UILabel()
    private let metaLabel = UILabel()
    private let subscribeButton = UIButton(type: .system)
    private let videosButton = UIButton(type: .system)
    private var videosCollectionView: UICollectionView!
    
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
        title = profile.name
        setupViews()
        fill()
        loadVideos()
    }
    
    private func setupViews() {
        view.addSubview(scrollView)
        scrollView.addSubview(contentView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        contentView.translatesAutoresizingMaskIntoConstraints = false
        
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
        cfg2.title = "Voir les vidéos"
        cfg2.image = UIImage(systemName: "play.rectangle")
        cfg2.imagePadding = 8
        cfg2.buttonSize = .large
        cfg2.cornerStyle = .large
        cfg2.baseForegroundColor = .systemOrange
        videosButton.configuration = cfg2
        videosButton.translatesAutoresizingMaskIntoConstraints = false
        videosButton.addTarget(self, action: #selector(onVideosTap), for: .touchUpInside)
        
        let layout = UICollectionViewCompositionalLayout { _, _ in
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1)))
            item.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6)
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .absolute(170), heightDimension: .absolute(240)), subitems: [item])
            let section = NSCollectionLayoutSection(group: group)
            section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
            section.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 20, bottom: 32, trailing: 20)
            section.interGroupSpacing = 12
            return section
        }
        videosCollectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        videosCollectionView.translatesAutoresizingMaskIntoConstraints = false
        videosCollectionView.backgroundColor = .clear
        videosCollectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)
        videosCollectionView.dataSource = self
        videosCollectionView.delegate = self
        
        contentView.addSubview(avatarView)
        contentView.addSubview(nameLabel)
        contentView.addSubview(metaLabel)
        contentView.addSubview(subscribeButton)
        contentView.addSubview(videosButton)
        contentView.addSubview(videosCollectionView)
        
        scrollView.addSubview(contentView)
        
        view.addSubview(scrollView)
        
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            
            contentView.topAnchor.constraint(equalTo: scrollView.topAnchor),
            contentView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            contentView.widthAnchor.constraint(equalTo: scrollView.widthAnchor),
            
            avatarView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            avatarView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 100),
            avatarView.heightAnchor.constraint(equalToConstant: 100),
            
            nameLabel.topAnchor.constraint(equalTo: avatarView.bottomAnchor, constant: 16),
            nameLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            
            metaLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 8),
            metaLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),
            
            subscribeButton.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 20),
            subscribeButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            subscribeButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            subscribeButton.heightAnchor.constraint(equalToConstant: 50),
            
            videosButton.topAnchor.constraint(equalTo: subscribeButton.bottomAnchor, constant: 12),
            videosButton.leadingAnchor.constraint(equalTo: subscribeButton.leadingAnchor),
            videosButton.trailingAnchor.constraint(equalTo: subscribeButton.trailingAnchor),
            videosButton.heightAnchor.constraint(equalToConstant: 50),
            
            videosCollectionView.topAnchor.constraint(equalTo: videosButton.bottomAnchor, constant: 20),
            videosCollectionView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            videosCollectionView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            videosCollectionView.heightAnchor.constraint(equalToConstant: 260),
            videosCollectionView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -32),
            
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            
            contentView.topAnchor.constraint(equalTo: scrollView.topAnchor),
            contentView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            contentView.widthAnchor.constraint(equalTo: scrollView.widthAnchor)
        ])
        
        if let url = URL(string: profile.avatarURL ?? "") {
            avatarView.sd_setImage(with: url, placeholderImage: nil, options: [.continueInBackground, .scaleDownLargeImages])
        }
    }
    
    private func fill() {
        nameLabel.text = profile.name
        var meta: [String] = []
        if let c = profile.videoCountText, !c.isEmpty { meta.append(c) }
        if let v = profile.viewsText, !v.isEmpty { meta.append(v) }
        if meta.isEmpty { meta.append(kind.label) }
        metaLabel.text = meta.joined(separator: " · ")
    }
    
    private func loadVideos() {
        // TODO: Implement profile videos loading
    }
    
    @objc private func onSubscribeTap() {
        ThemeManager.shared.haptic()
    }
    
    @objc private func onVideosTap() {
        ThemeManager.shared.haptic()
    }
}

extension ProfileDetailViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func collectionView(_ cv: UICollectionView, numberOfItemsInSection s: Int) -> Int { videos.count }
    func collectionView(_ cv: UICollectionView, cellForItemAt ip: IndexPath) -> UICollectionViewCell {
        let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
        cell.configure(with: videos[ip.item])
        return cell
    }
    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        ThemeManager.shared.haptic()
        let v = videos[ip.item]
        let d = VideoDetailViewController()
        d.video = v
        d.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) { d.sheetPresentationController?.detents = [.large()]; d.sheetPresentationController?.prefersGrabberVisible = true; d.sheetPresentationController?.preferredCornerRadius = 24 }
        present(d, animated: true)
    }
}