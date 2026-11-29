//
//  HomeViewController.swift
//  unusable_app
//
//  V28: Native HIG-compliant Home - trending sections, safe-area search
//

import UIKit

final class HomeViewController: UIViewController {
    private let refreshControl = UIRefreshControl()
    private var trendingSections: [TrendingSection] = []
    private var isLoading = false
    
    private let headerView: UIView = {
        let v = UIView(); v.translatesAutoresizingMaskIntoConstraints = false; return v
    }()
    
    private let titleLabel: UILabel = {
        let l = UILabel(); l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .systemFont(ofSize: 34, weight: .bold)
        l.text = "unusable_app"
        l.textColor = .label
        return l
    }()
    
    private let searchButton: UIButton = {
        var cfg = UIButton.Configuration.plain()
        cfg.title = "Rechercher"
        cfg.image = UIImage(systemName: "magnifyingglass")
        cfg.imagePadding = 10
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        cfg.baseForegroundColor = .label
        let b = UIButton(configuration: cfg)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.backgroundColor = .secondarySystemGroupedBackground
        b.layer.cornerRadius = 12
        b.layer.cornerCurve = .continuous
        b.layer.shadowColor = UIColor.black.cgColor
        b.layer.shadowOpacity = 0.08
        b.layer.shadowRadius = 8
        b.layer.shadowOffset = CGSize(width: 0, height: 2)
        return b
    }()
    
    private let themeButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 20, weight: .medium)
        b.setImage(UIImage(systemName: "circle.lefthalf.filled", withConfiguration: cfg), for: .normal)
        b.tintColor = .systemOrange
        b.accessibilityLabel = "Changer de thème"
        return b
    }()
    
    private var collectionView: UICollectionView!
    private let refreshControl = UIRefreshControl()
    private var trendingSections: [TrendingSection] = []
    private var isLoading = false
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        setupHeader()
        setupCollectionView()
        setupRefreshControl()
        registerForTraitChanges()
        loadTrending()
    }
    
    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            updateColors()
        }
    }
    
    private func registerForTraitChanges() {
        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: HomeViewController, _) in
                self.updateColors()
            }
        }
    }
    
    private func setupHeader() {
        view.addSubview(headerView)
        headerView.addSubview(titleLabel)
        headerView.addSubview(searchButton)
        headerView.addSubview(themeButton)
        
        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            
            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 20),
            titleLabel.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: themeButton.leadingAnchor, constant: -12),
            
            themeButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -20),
            themeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            themeButton.widthAnchor.constraint(equalToConstant: 44),
            themeButton.heightAnchor.constraint(equalToConstant: 44),
            
            searchButton.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
            searchButton.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 20),
            searchButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -20),
            searchButton.bottomAnchor.constraint(equalTo: headerView.bottomAnchor, constant: -12),
            searchButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        ])
        
        searchButton.addTarget(self, action: #selector(onSearchTap), for: .touchUpInside)
        themeButton.addTarget(self, action: #selector(onThemeTap), for: .touchUpInside)
    }
    
    private func setupCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] section, _ in
            self?.makeSectionLayout()
        }
        
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.delegate = self
        collectionView.dataSource = self
        collectionView.backgroundColor = .clear
        collectionView.showsVerticalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .automatic
        
        collectionView.register(SectionHeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: SectionHeaderView.reuseID)
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)
        
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }
    
    private func makeSectionLayout() -> NSCollectionLayoutSection {
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1)))
        item.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6)
        
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .absolute(170), heightDimension: .absolute(240)), subitems: [item])
        
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
        section.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 20, bottom: 32, trailing: 20)
        section.interGroupSpacing = 12
        
        let header = NSCollectionLayoutBoundarySupplementaryItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(44)), elementKind: UICollectionView.elementKindSectionHeader, alignment: .topLeading)
        header.pinToVisibleBounds = true
        section.boundarySupplementaryItems = [header]
        
        return section
    }
    
    private func setupRefreshControl() {
        refreshControl.tintColor = .systemOrange
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl
    }
    
    private func updateColors() {
        view.backgroundColor = .systemGroupedBackground
        headerView.backgroundColor = .clear
        titleLabel.textColor = .label
        searchButton.backgroundColor = .secondarySystemGroupedBackground
        collectionView.reloadData()
    }
    
    @objc private func onSearchTap() {
        ThemeManager.shared.haptic()
        tabBarController?.selectedIndex = 1
    }
    
    @objc private func onThemeTap() {
        ThemeManager.shared.haptic()
        ThemeManager.shared.mode = ThemeManager.shared.mode == .dark ? .light : .dark
        updateColors()
    }
    
    @objc private func onRefresh() { loadTrending() }
    
    private func loadTrending() {
        guard !isLoading else { return }
        isLoading = true
        
        Task { [weak self] in
            do {
                let secs = try await ModernAPIService.shared.trendingSections()
                await MainActor.run {
                    guard let self = self else { return }
                    self.trendingSections = secs
                    self.isLoading = false
                    self.refreshControl.endRefreshing()
                    self.collectionView.reloadData()
                }
            } catch {
                await MainActor.run {
                    guard let self = self else { return }
                    self.isLoading = false
                    self.refreshControl.endRefreshing()
                    self.showError(error.localizedDescription)
                }
            }
        }
    }
    
    private func showError(_ msg: String) {
        let alert = UIAlertController(title: "Erreur", message: msg, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Réessayer", style: .default) { [weak self] _ in self?.loadTrending() })
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        present(alert, animated: true)
    }
}

extension HomeViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func numberOfSections(in cv: UICollectionView) -> Int { trendingSections.count }
    
    func collectionView(_ cv: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        trendingSections[section].videos.count
    }
    
    func collectionView(_ cv: UICollectionView, viewForSupplementaryElementOfKind kind: String, at ip: IndexPath) -> UICollectionReusableView {
        guard kind == UICollectionView.elementKindSectionHeader else { return UICollectionReusableView() }
        let h = cv.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: SectionHeaderView.reuseID, for: ip) as! SectionHeaderView
        h.configure(trendingSections[ip.section].title)
        return h
    }
    
    func collectionView(_ cv: UICollectionView, cellForItemAt ip: IndexPath) -> UICollectionViewCell {
        let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
        cell.configure(with: trendingSections[ip.section].videos[ip.item])
        return cell
    }
    
    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        ThemeManager.shared.haptic()
        let v = trendingSections[ip.section].videos[ip.item]
        let detail = VideoDetailViewController()
        detail.video = v
        detail.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            detail.sheetPresentationController?.detents = [.large()]
            detail.sheetPresentationController?.prefersGrabberVisible = true
            detail.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(detail, animated: true)
    }
}

final class SectionHeaderView: UICollectionReusableView {
    static let reuseID = "SectionHeader"
    private let label = UILabel()
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 22, weight: .bold)
        label.textColor = .label
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            label.topAnchor.constraint(equalTo: topAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    func configure(_ title: String) { label.text = title }
}