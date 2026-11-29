//
//  SearchViewController.swift
//  unusable_app
//
//  V28: Native Search with autocomplete - zero dependencies
//

import UIKit

final class SearchViewController: UIViewController, UISearchResultsUpdating, UISearchControllerDelegate, UISearchBarDelegate, UICollectionViewDelegate, UIScrollViewDelegate {
    
    var embedded = false
    var presetKindIndex: Int?
    var autoSearchStarOnAppear = false
    
    private let searchController = UISearchController(searchResultsController: nil)
    private let scopeSegmented = UISegmentedControl(items: ["Comptes", "Vidéos"])
    private let kindSegmented = UISegmentedControl(items: ["Tous", "Stars", "Modèles", "Chaînes"])
    
    private let suggestionsContainer: UIView = {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.isHidden = true
        v.backgroundColor = .systemGroupedBackground
        return v
    }()
    
    private let suggestionsSegmented: UISegmentedControl = {
        let c = UISegmentedControl(items: ["Vidéos", "Stars", "Modèles", "Chaînes"])
        c.translatesAutoresizingMaskIntoConstraints = false
        c.selectedSegmentIndex = 0
        return c
    }()
    
    private let suggestionsTable: UITableView = {
        let t = UITableView(frame: .zero, style: .insetGrouped)
        t.translatesAutoresizingMaskIntoConstraints = false
        t.register(UITableViewCell.self, forCellReuseIdentifier: "SuggestionCell")
        t.separatorStyle = .none
        t.backgroundColor = .clear
        t.isScrollEnabled = false
        return t
    }()
    
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private let refreshControl = UIRefreshControl()
    private let statusLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.numberOfLines = 0
        l.textAlignment = .center
        l.font = .preferredFont(forTextStyle: .body)
        l.adjustsFontForContentSizeCategory = true
        l.textColor = .secondaryLabel
        l.isHidden = true
        return l
    }()
    
    private var videos: [Video] = []
    private var profiles: [ProfileResult] = []
    private var searchSuggestions: SearchSuggestions?
    private var filters = SearchFilters()
    private var currentQuery = ""
    private var page = 1
    private var generation = 0
    private var loading = false
    private var lastPageReached = false
    
    private var showsVideos: Bool { scopeSegmented.selectedSegmentIndex == 1 }
    private var kindIndex: Int { kindSegmented.selectedSegmentIndex }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        setupSearchController()
        setupScopeControls()
        setupSuggestionsContainer()
        setupCollectionView()
        setupSuggestionsTable()
        applyPresets()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        collectionView.reloadData()
        guard autoSearchStarOnAppear, let star = UserPreferences.shared.starToFind else { return }
        UserPreferences.shared.starToFind = nil
        searchController.searchBar.text = star
        scopeSegmented.selectedSegmentIndex = 0
        kindSegmented.selectedSegmentIndex = 1
        updateScopeVisibility()
        searchController.isActive = true
        performSearch(reset: true)
    }
    
    private func setupSearchController() {
        searchController.searchResultsUpdater = self
        searchController.delegate = self
        searchController.searchBar.delegate = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = "Rechercher vidéos, stars, chaînes…"
        searchController.searchBar.searchBarStyle = .minimal
        searchController.searchBar.setValue("Annuler", forKey: "cancelButtonText")
        searchController.hidesNavigationBarDuringPresentation = false
        
        if #available(iOS 13.0, *) {
            searchController.searchBar.searchTextField.clearButtonMode = .whileEditing
        }
        
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true
        
        scopeSegmented.selectedSegmentIndex = 0
        scopeSegmented.addTarget(self, action: #selector(onScopeChanged), for: .valueChanged)
        searchController.searchBar.scopeButtonTitles = ["Comptes", "Vidéos"]
        searchController.searchBar.showsScopeBar = true
        searchController.searchBar.delegate = self
    }
    
    private func setupScopeControls() {
        kindSegmented.selectedSegmentIndex = 0
        kindSegmented.addTarget(self, action: #selector(onKindChanged), for: .valueChanged)
        kindSegmented.isHidden = true
    }
    
    private func setupSuggestionsContainer() {
        view.addSubview(suggestionsContainer)
        NSLayoutConstraint.activate([
            suggestionsContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            suggestionsContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            suggestionsContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            suggestionsContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        
        suggestionsContainer.addSubview(suggestionsSegmented)
        NSLayoutConstraint.activate([
            suggestionsSegmented.topAnchor.constraint(equalTo: suggestionsContainer.topAnchor, constant: 12),
            suggestionsSegmented.leadingAnchor.constraint(equalTo: suggestionsContainer.leadingAnchor, constant: 16),
            suggestionsSegmented.trailingAnchor.constraint(equalTo: suggestionsContainer.trailingAnchor, constant: -16),
            suggestionsSegmented.heightAnchor.constraint(equalToConstant: 36)
        ])
        suggestionsSegmented.addTarget(self, action: #selector(onSuggestionTabChanged), for: .valueChanged)
        
        suggestionsContainer.addSubview(suggestionsTable)
        NSLayoutConstraint.activate([
            suggestionsTable.topAnchor.constraint(equalTo: suggestionsSegmented.bottomAnchor, constant: 8),
            suggestionsTable.leadingAnchor.constraint(equalTo: suggestionsContainer.leadingAnchor),
            suggestionsTable.trailingAnchor.constraint(equalTo: suggestionsContainer.trailingAnchor),
            suggestionsTable.bottomAnchor.constraint(equalTo: suggestionsContainer.bottomAnchor)
        ])
        suggestionsTable.delegate = self
        suggestionsTable.dataSource = self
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
        collectionView.delegate = self
        collectionView.backgroundColor = .clear
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)
        collectionView.register(ProfileCell.self, forCellWithReuseIdentifier: ProfileCell.reuseID)
        
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        
        refreshControl.tintColor = .systemOrange
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        
        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { [weak self] cv, ip, id in
            guard let self = self else { return nil }
            if self.showsVideos {
                let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
                if let v = self.videos.first(where: { ($0.videoID ?? "") == id }) { cell.configure(with: v) }
                return cell
            }
            let cell = cv.dequeueReusableCell(withReuseIdentifier: ProfileCell.reuseID, for: ip) as! ProfileCell
            if let p = self.profiles.first(where: { $0.id == id }) { cell.configure(with: p, kind: self.kindForIndex(self.kindIndex)) }
            return cell
        }
        
        view.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])
    }
    
    private func setupSuggestionsTable() {
        suggestionsTable.rowHeight = 56
        suggestionsTable.sectionHeaderHeight = 32
    }
    
    private func applyPresets() {
        if let i = presetKindIndex {
            scopeSegmented.selectedSegmentIndex = 0
            kindSegmented.selectedSegmentIndex = i
        }
        updateScopeVisibility()
    }
    
    private func updateScopeVisibility() {
        kindSegmented.isHidden = showsVideos
        searchController.searchBar.scopeButtonTitles = showsVideos ? nil : ["Tous", "Stars", "Modèles", "Chaînes"]
        searchController.searchBar.selectedScopeButtonIndex = kindIndex
    }
    
    func searchControllerDidBecomeActive(_ sc: UISearchController) {
        if !sc.searchBar.text!.isEmpty { showSuggestions() }
    }
    
    func searchControllerDidEndActive(_ sc: UISearchController) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.hideSuggestions() }
    }
    
    func updateSearchResults(for sc: UISearchController) {
        let t = sc.searchBar.text ?? ""
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(debouncedSuggest(_:)), object: nil)
        perform(#selector(debouncedSuggest(_:)), with: t, afterDelay: 0.25)
    }
    
    func searchBarSearchButtonClicked(_ sb: UISearchBar) {
        sb.resignFirstResponder()
        hideSuggestions()
        performSearch(reset: true)
    }
    
    func searchBar(_ sb: UISearchBar, selectedScopeButtonIndexDidChange idx: Int) {
        kindSegmented.selectedSegmentIndex = idx
        onKindChanged()
    }
    
    @objc private func debouncedSuggest(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2 else {
            searchSuggestions = nil
            suggestionsTable.reloadData()
            suggestionsContainer.isHidden = true
            return
        }
        Task { [weak self] in
            do {
                let s = try await ModernAPIService.shared.searchSuggestions(query: t)
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.searchSuggestions = s
                    self.suggestionsTable.reloadData()
                    self.suggestionsContainer.isHidden = false
                }
            } catch {
                await MainActor.run { [weak self] in self?.searchSuggestions = nil; self?.suggestionsTable.reloadData() }
            }
        }
    }
    
    @objc private func onSuggestionTabChanged() { suggestionsTable.reloadData() }
    
    private func showSuggestions() { if searchSuggestions != nil { suggestionsContainer.isHidden = false } }
    private func hideSuggestions() { suggestionsContainer.isHidden = true }
    
    @objc private func onScopeChanged() {
        ThemeManager.shared.haptic()
        updateScopeVisibility()
        hideSuggestions()
        restartSearch()
    }
    
    @objc private func onKindChanged() {
        ThemeManager.shared.haptic()
        searchController.searchBar.selectedScopeButtonIndex = kindIndex
        hideSuggestions()
        restartSearch()
    }
    
    @objc private func onRefresh() { restartSearch() }
    
    private func restartSearch() {
        page = 1; videos = []; profiles = []; lastPageReached = false
        applySnapshot()
        if !currentQuery.isEmpty { performSearch(reset: false) }
    }
    
    private func performSearch(reset: Bool) {
        let t = searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !t.isEmpty else { currentQuery = ""; videos = []; profiles = []; refreshControl.endRefreshing(); applySnapshot(); return }
        if reset { page = 1; videos = []; profiles = []; lastPageReached = false }
        currentQuery = t
        generation += 1
        let gen = generation, pg = page, sv = showsVideos, ki = kindIndex, flt = filters
        loading = true
        
        Task { [weak self] in
            guard let self = self else { return }
            do {
                if sv {
                    let found = try await ModernAPIService.shared.searchVideos(query: t, filters: flt, page: pg)
                    await MainActor.run {
                        guard gen == self.generation else { return }
                        let known = Set(self.videos.compactMap { $0.videoID })
                        self.videos.append(contentsOf: found.filter { !known.contains($0.videoID ?? "") })
                        self.lastPageReached = found.count < 30
                        self.finishLoading()
                    }
                } else {
                    let found: [ProfileResult]
                    if ki == 0 { found = await ModernAPIService.shared.searchAllProfiles(query: t, page: pg) }
                    else {
                        let k: ProfileKind = ki == 1 ? .pornstars : (ki == 2 ? .models : .channels)
                        found = (try? await ModernAPIService.shared.searchProfiles(query: t, kind: k, page: pg)) ?? []
                    }
                    await MainActor.run {
                        guard gen == self.generation else { return }
                        let known = Set(self.profiles.map { $0.id })
                        self.profiles.append(contentsOf: found.filter { !known.contains($0.id) })
                        self.lastPageReached = found.count < 20
                        self.finishLoading()
                    }
                }
            } catch {
                await MainActor.run { guard gen == self.generation else { return }; self.finishLoading(); self.statusLabel.text = error.localizedDescription; self.statusLabel.isHidden = false }
            }
        }
    }
    
    private func finishLoading() { loading = false; refreshControl.endRefreshing(); applySnapshot() }
    
    func scrollViewDidScroll(_ sv: UIScrollView) {
        guard !loading, !lastPageReached, !currentQuery.isEmpty, sv.contentSize.height > sv.bounds.height else { return }
        if sv.contentOffset.y > sv.contentSize.height - sv.bounds.height - 240 {
            page += 1; performSearch(reset: false)
        }
    }
    
    @objc private func onFilterTap() {
        ThemeManager.shared.haptic()
        let sheet = UIAlertController(title: "Filtres", message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Catégorie: \(filters.categoryLabel ?? "Toutes")", style: .default) { [weak self] _ in self?.pickCategory() })
        sheet.addAction(UIAlertAction(title: "Tri: \(filters.sort.label)", style: .default) { [weak self] _ in self?.pickSort() })
        sheet.addAction(UIAlertAction(title: "Durée min: \(filters.minimumDurationMinutes) min", style: .default) { [weak self] _ in self?.showOptions("Durée minimale", ["0","5","10","20","30"]) { v in self?.filters.minimumDurationMinutes = Int(v) ?? 0; self?.performSearch(reset: true) } })
        sheet.addAction(UIAlertAction(title: "Note min: \(filters.minimumRating)", style: .default) { [weak self] _ in self?.showOptions("Note minimale", ["50","70","80","85","90"]) { v in self?.filters.minimumRating = Int(v) ?? 80; self?.performSearch(reset: true) } })
        sheet.addAction(UIAlertAction(title: filters.onlyHD ? "HD: activé" : "HD: désactivé", style: .default) { [weak self] _ in self?.filters.onlyHD.toggle(); self?.performSearch(reset: true) })
        sheet.addAction(UIAlertAction(title: "Réinitialiser", style: .destructive) { [weak self] _ in self?.filters = SearchFilters(); self?.performSearch(reset: true) })
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        sheet.popoverPresentationController?.sourceView = view
        present(sheet, animated: true)
    }
    
    private func pickCategory() {
        Task { [weak self] in
            let items = try? await ModernAPIService.shared.categories()
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                var opts = ["Toutes"]; opts.append(contentsOf: (items ?? []).prefix(60).map { $0.name })
                self.showOptions("Catégorie", opts) { v in
                    if v == "Toutes" { self.filters.category = nil; self.filters.categoryLabel = nil }
                    else { self.filters.category = v; self.filters.categoryLabel = v }
                    self.performSearch(reset: true)
                }
            }
        }
    }
    
    private func pickSort() {
        showOptions("Tri", VideoSort.allCases.map { $0.label }) { [weak self] v in
            for o in VideoSort.allCases where o.label == v { self?.filters.sort = o }
            self?.performSearch(reset: true)
        }
    }
    
    private func showOptions(_ title: String, _ opts: [String], _ pick: @escaping (String) -> Void) {
        let s = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        for o in opts { s.addAction(UIAlertAction(title: o, style: .default) { _ in pick(o) }) }
        s.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        s.popoverPresentationController?.sourceView = view
        present(s, animated: true)
    }
    
    private func kindForIndex(_ idx: Int) -> ProfileKind {
        idx == 1 ? .pornstars : (idx == 2 ? .models : .channels)
    }
    
    private func applySnapshot() {
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0])
        if showsVideos { snap.appendItems(videos.map { $0.videoID ?? UUID().uuidString }, toSection: 0) }
        else { snap.appendItems(profiles.map { $0.id }, toSection: 0) }
        dataSource.apply(snap, animatingDifferences: false)
        if snap.numberOfItems == 0 {
            statusLabel.text = currentQuery.isEmpty ? "Saisissez un terme." : "Aucun résultat."
            statusLabel.isHidden = false
        } else { statusLabel.isHidden = true }
    }
    
    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        guard let id = dataSource?.itemIdentifier(for: ip) else { return }
        ThemeManager.shared.haptic()
        if showsVideos {
            guard let v = videos.first(where: { ($0.videoID ?? "") == id }) else { return }
            let d = VideoDetailViewController(); d.video = v; d.modalPresentationStyle = .pageSheet
            if #available(iOS 15.0, *) { d.sheetPresentationController?.detents = [.large()]; d.sheetPresentationController?.prefersGrabberVisible = true; d.sheetPresentationController?.preferredCornerRadius = 24 }
            present(d, animated: true)
        } else {
            guard let p = profiles.first(where: { $0.id == id }) else { return }
            let d = ProfileDetailViewController(); d.profile = p; d.modalPresentationStyle = .pageSheet
            if #available(iOS 15.0, *) { d.sheetPresentationController?.detents = [.large()]; d.sheetPresentationController?.prefersGrabberVisible = true; d.sheetPresentationController?.preferredCornerRadius = 24 }
            present(d, animated: true)
        }
    }
    
    func searchForCategory(_ cat: String) {
        scopeSegmented.selectedSegmentIndex = 1
        updateScopeVisibility()
        searchController.searchBar.text = cat
        performSearch(reset: true)
    }
    
    @objc private func onScopeChanged() {
        ThemeManager.shared.haptic()
        updateScopeVisibility()
        hideSuggestions()
        restartSearch()
    }
    
    @objc private func onKindChanged() {
        ThemeManager.shared.haptic()
        searchController.searchBar.selectedScopeButtonIndex = kindIndex
        hideSuggestions()
        restartSearch()
    }
    
    @objc private func onSuggestionTabChanged() { suggestionsTable.reloadData() }
    
    private func showSuggestions() { if searchSuggestions != nil { suggestionsContainer.isHidden = false } }
    private func hideSuggestions() { suggestionsContainer.isHidden = true }
    
    private func kindForIndex(_ idx: Int) -> ProfileKind { idx == 1 ? .pornstars : (idx == 2 ? .models : .channels) }
    
    private func applySnapshot() {
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0])
        if showsVideos { snap.appendItems(videos.map { $0.videoID ?? UUID().uuidString }, toSection: 0) }
        else { snap.appendItems(profiles.map { $0.id }, toSection: 0) }
        dataSource.apply(snap, animatingDifferences: false)
        if snap.numberOfItems == 0 {
            statusLabel.text = currentQuery.isEmpty ? "Saisissez un terme." : "Aucun résultat."
            statusLabel.isHidden = false
        } else { statusLabel.isHidden = true }
    }
    
    // MARK: - Suggestions Table
    
    private func setupSuggestionsTable() {
        suggestionsTable.rowHeight = 56
        suggestionsTable.sectionHeaderHeight = 32
    }
    
    @objc private func debouncedSuggest(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2 else {
            searchSuggestions = nil
            suggestionsTable.reloadData()
            suggestionsContainer.isHidden = true
            return
        }
        Task { [weak self] in
            do {
                let s = try await ModernAPIService.shared.searchSuggestions(query: t)
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.searchSuggestions = s
                    self.suggestionsTable.reloadData()
                    self.suggestionsContainer.isHidden = false
                }
            } catch {
                await MainActor.run { [weak self] in self?.searchSuggestions = nil; self?.suggestionsTable.reloadData() }
            }
        }
    }
    
    @objc private func onSuggestionTabChanged() { suggestionsTable.reloadData() }
    
    private func showSuggestions() { if searchSuggestions != nil { suggestionsContainer.isHidden = false } }
    private func hideSuggestions() { suggestionsContainer.isHidden = true }
    
    func searchControllerDidBecomeActive(_ sc: UISearchController) {
        if !sc.searchBar.text!.isEmpty { showSuggestions() }
    }
    
    func searchControllerDidEndActive(_ sc: UISearchController) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.hideSuggestions() }
    }
    
    func updateSearchResults(for sc: UISearchController) {
        let t = sc.searchBar.text ?? ""
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(debouncedSuggest(_:)), object: nil)
        perform(#selector(debouncedSuggest(_:)), with: t, afterDelay: 0.25)
    }
    
    func searchBarSearchButtonClicked(_ sb: UISearchBar) {
        sb.resignFirstResponder()
        hideSuggestions()
        performSearch(reset: true)
    }
    
    func searchBar(_ sb: UISearchBar, selectedScopeButtonIndexDidChange idx: Int) {
        kindSegmented.selectedSegmentIndex = idx
        onKindChanged()
    }
    
    private func setupSuggestionsContainer() {
        view.addSubview(suggestionsContainer)
        NSLayoutConstraint.activate([
            suggestionsContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            suggestionsContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            suggestionsContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            suggestionsContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        
        suggestionsContainer.addSubview(suggestionsSegmented)
        NSLayoutConstraint.activate([
            suggestionsSegmented.topAnchor.constraint(equalTo: suggestionsContainer.topAnchor, constant: 12),
            suggestionsSegmented.leadingAnchor.constraint(equalTo: suggestionsContainer.leadingAnchor, constant: 16),
            suggestionsSegmented.trailingAnchor.constraint(equalTo: suggestionsContainer.trailingAnchor, constant: -16),
            suggestionsSegmented.heightAnchor.constraint(equalToConstant: 36)
        ])
        suggestionsSegmented.addTarget(self, action: #selector(onSuggestionTabChanged), for: .valueChanged)
        
        suggestionsContainer.addSubview(suggestionsTable)
        NSLayoutConstraint.activate([
            suggestionsTable.topAnchor.constraint(equalTo: suggestionsSegmented.bottomAnchor, constant: 8),
            suggestionsTable.leadingAnchor.constraint(equalTo: suggestionsContainer.leadingAnchor),
            suggestionsTable.trailingAnchor.constraint(equalTo: suggestionsContainer.trailingAnchor),
            suggestionsTable.bottomAnchor.constraint(equalTo: suggestionsContainer.bottomAnchor)
        ])
        suggestionsTable.delegate = self
        suggestionsTable.dataSource = self
    }
    
    private func setupScopeControls() {
        kindSegmented.selectedSegmentIndex = 0
        kindSegmented.addTarget(self, action: #selector(onKindChanged), for: .valueChanged)
        kindSegmented.isHidden = true
    }
    
    private func setupSearchController() {
        searchController.searchResultsUpdater = self
        searchController.delegate = self
        searchController.searchBar.delegate = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = "Rechercher vidéos, stars, chaînes…"
        searchController.searchBar.searchBarStyle = .minimal
        searchController.searchBar.setValue("Annuler", forKey: "cancelButtonText")
        searchController.hidesNavigationBarDuringPresentation = false
        
        if #available(iOS 13.0, *) {
            searchController.searchBar.searchTextField.clearButtonMode = .whileEditing
        }
        
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true
        
        scopeSegmented.selectedSegmentIndex = 0
        scopeSegmented.addTarget(self, action: #selector(onScopeChanged), for: .valueChanged)
        searchController.searchBar.scopeButtonTitles = ["Comptes", "Vidéos"]
        searchController.searchBar.showsScopeBar = true
        searchController.searchBar.delegate = self
    }
    
    private func setupScopeControls() {
        kindSegmented.selectedSegmentIndex = 0
        kindSegmented.addTarget(self, action: #selector(onKindChanged), for: .valueChanged)
        kindSegmented.isHidden = true
    }
    
    private func setupSuggestionsContainer() {
        view.addSubview(suggestionsContainer)
        NSLayoutConstraint.activate([
            suggestionsContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            suggestionsContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            suggestionsContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            suggestionsContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        
        suggestionsContainer.addSubview(suggestionsSegmented)
        NSLayoutConstraint.activate([
            suggestionsSegmented.topAnchor.constraint(equalTo: suggestionsContainer.topAnchor, constant: 12),
            suggestionsSegmented.leadingAnchor.constraint(equalTo: suggestionsContainer.leadingAnchor, constant: 16),
            suggestionsSegmented.trailingAnchor.constraint(equalTo: suggestionsContainer.trailingAnchor, constant: -16),
            suggestionsSegmented.heightAnchor.constraint(equalToConstant: 36)
        ])
        suggestionsSegmented.addTarget(self, action: #selector(onSuggestionTabChanged), for: .valueChanged)
        
        suggestionsContainer.addSubview(suggestionsTable)
        NSLayoutConstraint.activate([
            suggestionsTable.topAnchor.constraint(equalTo: suggestionsSegmented.bottomAnchor, constant: 8),
            suggestionsTable.leadingAnchor.constraint(equalTo: suggestionsContainer.leadingAnchor),
            suggestionsTable.trailingAnchor.constraint(equalTo: suggestionsContainer.trailingAnchor),
            suggestionsTable.bottomAnchor.constraint(equalTo: suggestionsContainer.bottomAnchor)
        ])
        suggestionsTable.delegate = self
        suggestionsTable.dataSource = self
    }
    
    private func setupCollectionView() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.delegate = self
        collectionView.backgroundColor = .clear
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)
        collectionView.register(ProfileCell.self, forCellWithReuseIdentifier: ProfileCell.reuseID)
        
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        
        refreshControl.tintColor = .systemOrange
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        
        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { [weak self] cv, ip, id in
            guard let self = self else { return nil }
            if self.showsVideos {
                let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
                if let v = self.videos.first(where: { ($0.videoID ?? "") == id }) { cell.configure(with: v) }
                return cell
            }
            let cell = cv.dequeueReusableCell(withReuseIdentifier: ProfileCell.reuseID, for: ip) as! ProfileCell
            if let p = self.profiles.first(where: { $0.id == id }) { cell.configure(with: p, kind: self.kindForIndex(self.kindIndex)) }
            return cell
        }
        
        view.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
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
    
    private func applyPresets() {
        if let i = presetKindIndex {
            scopeSegmented.selectedSegmentIndex = 0
            kindSegmented.selectedSegmentIndex = i
        }
        updateScopeVisibility()
    }
    
    private func updateScopeVisibility() {
        kindSegmented.isHidden = showsVideos
        searchController.searchBar.scopeButtonTitles = showsVideos ? nil : ["Tous", "Stars", "Modèles", "Chaînes"]
        searchController.searchBar.selectedScopeButtonIndex = kindIndex
    }
    
    func searchControllerDidBecomeActive(_ sc: UISearchController) {
        if !sc.searchBar.text!.isEmpty { showSuggestions() }
    }
    
    func searchControllerDidEndActive(_ sc: UISearchController) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.hideSuggestions() }
    }
    
    func updateSearchResults(for sc: UISearchController) {
        let t = sc.searchBar.text ?? ""
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(debouncedSuggest(_:)), object: nil)
        perform(#selector(debouncedSuggest(_:)), with: t, afterDelay: 0.25)
    }
    
    func searchBarSearchButtonClicked(_ sb: UISearchBar) {
        sb.resignFirstResponder()
        hideSuggestions()
        performSearch(reset: true)
    }
    
    func searchBar(_ sb: UISearchBar, selectedScopeButtonIndexDidChange idx: Int) {
        kindSegmented.selectedSegmentIndex = idx
        onKindChanged()
    }
    
    @objc private func debouncedSuggest(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2 else {
            searchSuggestions = nil
            suggestionsTable.reloadData()
            suggestionsContainer.isHidden = true
            return
        }
        Task { [weak self] in
            do {
                let s = try await ModernAPIService.shared.searchSuggestions(query: t)
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.searchSuggestions = s
                    self.suggestionsTable.reloadData()
                    self.suggestionsContainer.isHidden = false
                }
            } catch {
                await MainActor.run { [weak self] in self?.searchSuggestions = nil; self?.suggestionsTable.reloadData() }
            }
        }
    }
    
    @objc private func onSuggestionTabChanged() { suggestionsTable.reloadData() }
    
    private func showSuggestions() { if searchSuggestions != nil { suggestionsContainer.isHidden = false } }
    private func hideSuggestions() { suggestionsContainer.isHidden = true }
    
    @objc private func onScopeChanged() {
        ThemeManager.shared.haptic()
        updateScopeVisibility()
        hideSuggestions()
        restartSearch()
    }
    
    @objc private func onKindChanged() {
        ThemeManager.shared.haptic()
        searchController.searchBar.selectedScopeButtonIndex = kindIndex
        hideSuggestions()
        restartSearch()
    }
    
    @objc private func onRefresh() { restartSearch() }
    
    private func restartSearch() {
        page = 1; videos = []; profiles = []; lastPageReached = false
        applySnapshot()
        if !currentQuery.isEmpty { performSearch(reset: false) }
    }
    
    private func performSearch(reset: Bool) {
        let t = searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !t.isEmpty else { currentQuery = ""; videos = []; profiles = []; refreshControl.endRefreshing(); applySnapshot(); return }
        if reset { page = 1; videos = []; profiles = []; lastPageReached = false }
        currentQuery = t
        generation += 1
        let gen = generation, pg = page, sv = showsVideos, ki = kindIndex, flt = filters
        loading = true
        
        Task { [weak self] in
            guard let self = self else { return }
            do {
                if sv {
                    let found = try await ModernAPIService.shared.searchVideos(query: t, filters: flt, page: pg)
                    await MainActor.run {
                        guard gen == self.generation else { return }
                        let known = Set(self.videos.compactMap { $0.videoID })
                        self.videos.append(contentsOf: found.filter { !known.contains($0.videoID ?? "") })
                        self.lastPageReached = found.count < 30
                        self.finishLoading()
                    }
                } else {
                    let found: [ProfileResult]
                    if ki == 0 { found = await ModernAPIService.shared.searchAllProfiles(query: t, page: pg) }
                    else {
                        let k: ProfileKind = ki == 1 ? .pornstars : (ki == 2 ? .models : .channels)
                        found = (try? await ModernAPIService.shared.searchProfiles(query: t, kind: k, page: pg)) ?? []
                    }
                    await MainActor.run {
                        guard gen == self.generation else { return }
                        let known = Set(self.profiles.map { $0.id })
                        self.profiles.append(contentsOf: found.filter { !known.contains($0.id) })
                        self.lastPageReached = found.count < 20
                        self.finishLoading()
                    }
                }
            } catch {
                await MainActor.run { guard gen == self.generation else { return }; self.finishLoading(); self.statusLabel.text = error.localizedDescription; self.statusLabel.isHidden = false }
            }
        }
    }
    
    private func finishLoading() { loading = false; refreshControl.endRefreshing(); applySnapshot() }
    
    func scrollViewDidScroll(_ sv: UIScrollView) {
        guard !loading, !lastPageReached, !currentQuery.isEmpty, sv.contentSize.height > sv.bounds.height else { return }
        if sv.contentOffset.y > sv.contentSize.height - sv.bounds.height - 240 {
            page += 1; performSearch(reset: false)
        }
    }
    
    @objc private func onFilterTap() {
        ThemeManager.shared.haptic()
        let sheet = UIAlertController(title: "Filtres", message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Catégorie: \(filters.categoryLabel ?? "Toutes")", style: .default) { [weak self] _ in self?.pickCategory() })
        sheet.addAction(UIAlertAction(title: "Tri: \(filters.sort.label)", style: .default) { [weak self] _ in self?.pickSort() })
        sheet.addAction(UIAlertAction(title: "Durée min: \(filters.minimumDurationMinutes) min", style: .default) { [weak self] _ in self?.showOptions("Durée minimale", ["0","5","10","20","30"]) { v in self?.filters.minimumDurationMinutes = Int(v) ?? 0; self?.performSearch(reset: true) } })
        sheet.addAction(UIAlertAction(title: "Note min: \(filters.minimumRating)", style: .default) { [weak self] _ in self?.showOptions("Note minimale", ["50","70","80","85","90"]) { v in self?.filters.minimumRating = Int(v) ?? 80; self?.performSearch(reset: true) } })
        sheet.addAction(UIAlertAction(title: filters.onlyHD ? "HD: activé" : "HD: désactivé", style: .default) { [weak self] _ in self?.filters.onlyHD.toggle(); self?.performSearch(reset: true) })
        sheet.addAction(UIAlertAction(title: "Réinitialiser", style: .destructive) { [weak self] _ in self?.filters = SearchFilters(); self?.performSearch(reset: true) })
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        sheet.popoverPresentationController?.sourceView = view
        present(sheet, animated: true)
    }
    
    private func pickCategory() {
        Task { [weak self] in
            let items = try? await ModernAPIService.shared.categories()
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                var opts = ["Toutes"]; opts.append(contentsOf: (items ?? []).prefix(60).map { $0.name })
                self.showOptions("Catégorie", opts) { v in
                    if v == "Toutes" { self.filters.category = nil; self.filters.categoryLabel = nil }
                    else { self.filters.category = v; self.filters.categoryLabel = v }
                    self.performSearch(reset: true)
                }
            }
        }
    }
    
    private func pickSort() {
        showOptions("Tri", VideoSort.allCases.map { $0.label }) { [weak self] v in
            for o in VideoSort.allCases where o.label == v { self?.filters.sort = o }
            self?.performSearch(reset: true)
        }
    }
    
    private func showOptions(_ title: String, _ opts: [String], _ pick: @escaping (String) -> Void) {
        let s = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        for o in opts { s.addAction(UIAlertAction(title: o, style: .default) { _ in pick(o) }) }
        s.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        s.popoverPresentationController?.sourceView = view
        present(s, animated: true)
    }
    
    private func kindForIndex(_ idx: Int) -> ProfileKind { idx == 1 ? .pornstars : (idx == 2 ? .models : .channels) }
    
    private func applySnapshot() {
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0])
        if showsVideos { snap.appendItems(videos.map { $0.videoID ?? UUID().uuidString }, toSection: 0) }
        else { snap.appendItems(profiles.map { $0.id }, toSection: 0) }
        dataSource.apply(snap, animatingDifferences: false)
        if snap.numberOfItems == 0 {
            statusLabel.text = currentQuery.isEmpty ? "Saisissez un terme." : "Aucun résultat."
            statusLabel.isHidden = false
        } else { statusLabel.isHidden = true }
    }
    
    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        guard let id = dataSource?.itemIdentifier(for: ip) else { return }
        ThemeManager.shared.haptic()
        if showsVideos {
            guard let v = videos.first(where: { ($0.videoID ?? "") == id }) else { return }
            let d = VideoDetailViewController(); d.video = v; d.modalPresentationStyle = .pageSheet
            if #available(iOS 15.0, *) { d.sheetPresentationController?.detents = [.large()]; d.sheetPresentationController?.prefersGrabberVisible = true; d.sheetPresentationController?.preferredCornerRadius = 24 }
            present(d, animated: true)
        } else {
            guard let p = profiles.first(where: { $0.id == id }) else { return }
            let d = ProfileDetailViewController(); d.profile = p; d.modalPresentationStyle = .pageSheet
            if #available(iOS 15.0, *) { d.sheetPresentationController?.detents = [.large()]; d.sheetPresentationController?.prefersGrabberVisible = true; d.sheetPresentationController?.preferredCornerRadius = 24 }
            present(d, animated: true)
        }
    }
    
    func searchForCategory(_ cat: String) {
        scopeSegmented.selectedSegmentIndex = 1
        updateScopeVisibility()
        searchController.searchBar.text = cat
        performSearch(reset: true)
    }
}

// MARK: - Suggestions Table

extension SearchViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tv: UITableView) -> Int {
        guard let s = searchSuggestions else { return 0 }
        switch suggestionsSegmented.selectedSegmentIndex {
        case 0: return s.queries.isEmpty ? 0 : 1
        case 1: return s.pornstars.isEmpty ? 0 : 1
        case 2: return s.models.isEmpty ? 0 : 1
        case 3: return s.channels.isEmpty ? 0 : 1
        default: return 0
        }
    }
    
    func tableView(_ tv: UITableView, titleForHeaderInSection s: Int) -> String? {
        guard let ss = searchSuggestions else { return nil }
        switch suggestionsSegmented.selectedSegmentIndex {
        case 0: return ss.queries.isEmpty ? nil : "Recherches suggérées"
        case 1: return ss.pornstars.isEmpty ? nil : "Stars"
        case 2: return ss.models.isEmpty ? nil : "Modèles"
        case 3: return ss.channels.isEmpty ? nil : "Chaînes"
        default: return nil
        }
    }
    
    func tableView(_ tv: UITableView, numberOfRowsInSection s: Int) -> Int {
        guard let ss = searchSuggestions else { return 0 }
        switch suggestionsSegmented.selectedSegmentIndex {
        case 0: return min(ss.queries.count, 10)
        case 1: return min(ss.pornstars.count, 10)
        case 2: return min(ss.models.count, 10)
        case 3: return min(ss.channels.count, 10)
        default: return 0
        }
    }
    
    func tableView(_ tv: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let cell = tv.dequeueReusableCell(withIdentifier: "SuggestionCell", for: ip)
        guard let ss = searchSuggestions else { return cell }
        let tab = suggestionsSegmented.selectedSegmentIndex
        
        var cfg = cell.defaultContentConfiguration()
        cfg.textProperties.font = .preferredFont(forTextStyle: .body)
        cfg.textProperties.adjustsFontForContentSizeCategory = true
        cfg.textProperties.color = .label
        cell.contentConfiguration = cfg
        cell.backgroundColor = .secondarySystemGroupedBackground
        cell.accessoryType = .disclosureIndicator
        
        switch tab {
        case 0:
            cfg.text = ss.queries[ip.row]
            cfg.image = UIImage(systemName: "magnifyingglass")
            cfg.imageProperties.tintColor = .secondaryLabel
        case 1:
            cfg.text = ss.pornstars[ip.row].name
            cfg.image = UIImage(systemName: "person.fill")
            cfg.imageProperties.tintColor = .secondaryLabel
        case 2:
            cfg.text = ss.models[ip.row].name
            cfg.image = UIImage(systemName: "person.2.fill")
            cfg.imageProperties.tintColor = .secondaryLabel
        case 3:
            cfg.text = ss.channels[ip.row].name
            cfg.image = UIImage(systemName: "tv.fill")
            cfg.imageProperties.tintColor = .secondaryLabel
        default: break
        }
        return cell
    }
    
    func tableView(_ tv: UITableView, didSelectRowAt ip: IndexPath) {
        tv.deselectRow(at: ip, animated: true)
        guard let ss = searchSuggestions else { return }
        let tab = suggestionsSegmented.selectedSegmentIndex
        ThemeManager.shared.haptic()
        
        switch tab {
        case 0:
            searchController.searchBar.text = ss.queries[ip.row]
            hideSuggestions(); searchController.searchBar.resignFirstResponder(); performSearch(reset: true)
        case 1:
            searchController.searchBar.text = ss.pornstars[ip.row].name
            hideSuggestions(); scopeSegmented.selectedSegmentIndex = 0; kindSegmented.selectedSegmentIndex = 1; updateScopeVisibility(); searchController.searchBar.resignFirstResponder(); performSearch(reset: true)
        case 2:
            searchController.searchBar.text = ss.models[ip.row].name
            hideSuggestions(); scopeSegmented.selectedSegmentIndex = 0; kindSegmented.selectedSegmentIndex = 2; updateScopeVisibility(); searchController.searchBar.resignFirstResponder(); performSearch(reset: true)
        case 3:
            searchController.searchBar.text = ss.channels[ip.row].name
            hideSuggestions(); scopeSegmented.selectedSegmentIndex = 0; kindSegmented.selectedSegmentIndex = 3; updateScopeVisibility(); searchController.searchBar.resignFirstResponder(); performSearch(reset: true)
        default: break
        }
    }
}