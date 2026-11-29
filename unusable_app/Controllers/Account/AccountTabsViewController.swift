//
//  AccountTabsViewController.swift
//  unusable_app
//
//  V28: Native account tabs - zero dependencies
//

import UIKit

final class AccountTabsViewController: UIViewController {
    var presetSectionIndex: Int? = 0
    
    private let segmented = UISegmentedControl(items: ["Favoris", "Historique", "Playlists", "Abonnements"])
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private let refreshControl = UIRefreshControl()
    private let statusLabel = UILabel()
    
    private var videos: [Video] = []
    private var playlists: [AccountPlaylist] = []
    private var subscriptions: [ProfileResult] = []
    private var currentSection = 0
    private var page = 1
    private var loading = false
    private var lastPage = false
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        title = "Mon compte"
        setupSegmented()
        setupCollectionView()
        setupRefreshControl()
        if let idx = presetSectionIndex {
            segmented.selectedSegmentIndex = idx
            currentSection = idx
        }
        loadSection()
    }
    
    private func setupSegmented() {
        segmented.translatesAutoresizingMaskIntoConstraints = false
        segmented.addTarget(self, action: #selector(onSegmentChanged), for: .valueChanged)
        view.addSubview(segmented)
        NSLayoutConstraint.activate([
            segmented.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            segmented.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            segmented.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            segmented.heightAnchor.constraint(equalToConstant: 36)
        ])
    }
    
    private func makeLayout() -> UICollectionViewLayout {
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1)))
        item.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .absolute(170), heightDimension: .absolute(240)), subitems: [item, item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
        section.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 32, trailing: 16)
        section.interGroupSpacing = 12
        return UICollectionViewCompositionalLayout(section: section)
    }
    
    private func setupCollectionView() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)
        collectionView.register(ProfileCell.self, forCellWithReuseIdentifier: ProfileCell.reuseID)
        
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: segmented.bottomAnchor, constant: 8),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        
        refreshControl.tintColor = .systemOrange
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        
        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { [weak self] cv, ip, id in
            guard let self = self else { return nil }
            if self.currentSection <= 1 {
                let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
                if let v = self.videos.first(where: { ($0.videoID ?? "") == id }) { cell.configure(with: v) }
                return cell
            } else if self.currentSection == 2 {
                let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
                return cell
            } else {
                let cell = cv.dequeueReusableCell(withReuseIdentifier: ProfileCell.reuseID, for: ip) as! ProfileCell
                if let p = self.subscriptions.first(where: { $0.id == id }) { cell.configure(with: p, kind: .channels) }
                return cell
            }
        }
        
        view.addSubview(statusLabel)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textAlignment = .center
        statusLabel.textColor = .secondaryLabel
        statusLabel.font = .preferredFont(forTextStyle: .body)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.numberOfLines = 0
        statusLabel.isHidden = true
        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])
    }
    
    private func setupRefreshControl() {
        refreshControl.tintColor = .systemOrange
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl
    }
    
    @objc private func onSegmentChanged() {
        ThemeManager.shared.haptic()
        currentSection = segmented.selectedSegmentIndex
        page = 1
        videos = []
        playlists = []
        subscriptions = []
        lastPage = false
        applySnapshot()
        loadSection()
    }
    
    @objc private func onRefresh() { loadSection() }
    
    private func loadSection() {
        guard !loading, AccountSession.shared.isLoggedIn else {
            showNotLoggedIn()
            return
        }
        loading = true
        
        let username = AccountSession.shared.accountUsername
        let section = currentSection
        let pg = page
        
        Task { [weak self] in
            do {
                var items: [Any] = []
                switch section {
                case 0: items = try await ModernAPIService.shared.accountVideos(section: .favorites, username: username, page: pg)
                case 1: items = try await ModernAPIService.shared.accountVideos(section: .history, username: username, page: pg)
                case 2: items = try await ModernAPIService.shared.accountPlaylists(username: username, page: pg)
                case 3: items = try await ModernAPIService.shared.accountSubscriptions(username: username, page: pg)
                default: break
                }
                
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.loading = false
                    self.refreshControl.endRefreshing()
                    switch section {
                    case 0, 1: self.videos = items as? [Video] ?? []
                    case 2: self.playlists = items as? [AccountPlaylist] ?? []
                    case 3: self.subscriptions = items as? [ProfileResult] ?? []
                    default: break
                    }
                    self.lastPage = items.count < 20
                    self.applySnapshot()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.loading = false; self?.refreshControl.endRefreshing()
                    self?.statusLabel.text = error.localizedDescription; self?.statusLabel.isHidden = false
                }
            }
        }
    }
    
    private func showNotLoggedIn() {
        videos = []; playlists = []; subscriptions = []
        statusLabel.text = "Connectez-vous pour voir cette section"
        statusLabel.isHidden = false
        applySnapshot()
    }
    
    private func applySnapshot() {
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0])
        if currentSection <= 1 { snap.appendItems(videos.map { $0.videoID ?? UUID().uuidString }, toSection: 0) }
        else if currentSection == 3 { snap.appendItems(subscriptions.map { $0.id }, toSection: 0) }
        dataSource.apply(snap, animatingDifferences: false)
        
        if snap.numberOfItems == 0 && !AccountSession.shared.isLoggedIn {
            statusLabel.text = "Connectez-vous pour voir cette section"
            statusLabel.isHidden = false
        } else if snap.numberOfItems == 0 {
            statusLabel.text = "Aucun contenu"
            statusLabel.isHidden = false
        } else { statusLabel.isHidden = true }
    }
    
    @objc private func onRefresh() {
        page = 1; videos = []; playlists = []; subscriptions = []; lastPage = false
        applySnapshot()
        loadSection()
    }
}

extension AccountTabsViewController: UICollectionViewDelegate {
    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        ThemeManager.shared.haptic()
        if currentSection <= 1, let v = videos.first(where: { ($0.videoID ?? "") == dataSource?.itemIdentifier(for: ip) ?? "" }) {
            let d = VideoDetailViewController(); d.video = v; d.modalPresentationStyle = .pageSheet
            if #available(iOS 15.0, *) { d.sheetPresentationController?.detents = [.large()]; d.sheetPresentationController?.prefersGrabberVisible = true; d.sheetPresentationController?.preferredCornerRadius = 24 }
            present(d, animated: true)
        } else if currentSection == 3, let p = subscriptions.first(where: { $0.id == dataSource?.itemIdentifier(for: ip) ?? "" }) {
            let d = ProfileDetailViewController(); d.profile = p; d.kind = .channels; d.modalPresentationStyle = .pageSheet
            if #available(iOS 15.0, *) { d.sheetPresentationController?.detents = [.large()]; d.sheetPresentationController?.prefersGrabberVisible = true; d.sheetPresentationController?.preferredCornerRadius = 24 }
            present(d, animated: true)
        }
    }
}