//
//  SearchViewController_V36.swift
//  unusable_app
//
//  V35: Unified native Search & Directory (`Vidéos` + `Comptes`: Tous, Stars, Modèles, Chaînes) —
//  responsive 16:9 widescreen video grid (`VideoCell_V35`), Popular Stars/Models/Channels
//  directory when switching to `Comptes`, strict autocomplete race protection, and
//  prefetching for both video thumbnails and profile avatars.
//

import UIKit

final class SearchViewController: UIViewController {
    var embedded = false
    var presetKindIndex: Int?
    var autoSearchStarOnAppear = false
    var screenTitle: String?

    private let searchController = UISearchController(searchResultsController: nil)
    private let kindSegmented = UISegmentedControl(items: ["Tous", "Stars", "Modèles", "Chaînes"])
    private let kindContainer = UIView()

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private let refreshControl = UIRefreshControl()

    private let suggestionsContainer = UIView()
    private let suggestionsTable = UITableView(frame: .zero, style: .insetGrouped)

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

    private enum SuggestionRow {
        case query(String)
        case profile(ProfileResult)
    }

    private struct SuggestionSection {
        let title: String
        let rows: [SuggestionRow]
    }

    private var suggestionSections: [SuggestionSection] = []
    private var videos: [Video] = []
    private var profiles: [ProfileResult] = []
    private var filters = SearchFilters()
    private var currentQuery = ""
    private var page = 1
    private var generation = 0
    private var suggestionGeneration = 0
    private var isEditingQuery = false
    private var loading = false
    private var lastPageReached = false
    private var searchTask: DispatchWorkItem?
    private var kindHeightConstraint: NSLayoutConstraint!

    private enum SearchMode { case videos, accounts }
    private var mode: SearchMode = .videos
    private var showsVideos: Bool { mode == .videos }
    private var kindIndex: Int { kindSegmented.selectedSegmentIndex }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        setupNavigation()
        setupKindControl()
        setupCollectionView()
        setupSuggestions()
        setupStatusLabel()
        applyPresets()
        NotificationCenter.default.addObserver(self, selector: #selector(onAccentChanged), name: .didChangeAccentColor, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func onAccentChanged() {
        let accent = ThemeManager.shared.accentColor
        navigationController?.navigationBar.tintColor = accent
        searchController.searchBar.tintColor = accent
        refreshControl.tintColor = accent
        collectionView?.reloadData()
        suggestionsTable.reloadData()
    }

    func scrollToTopIfPossible() {
        guard isViewLoaded, collectionView.contentOffset.y > -collectionView.adjustedContentInset.top else { return }
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if autoSearchStarOnAppear, let star = UserPreferences.shared.starToFind, !star.isEmpty {
            UserPreferences.shared.starToFind = nil
            hideSuggestions()
            searchController.searchBar.text = star
            setMode(.accounts)
            kindSegmented.selectedSegmentIndex = 1
            performSearch(reset: true)
        }
    }

    // MARK: - Setup

    private func setupNavigation() {
        title = screenTitle ?? "Recherche"
        navigationItem.largeTitleDisplayMode = .never

        searchController.searchResultsUpdater = nil
        searchController.delegate = self
        searchController.searchBar.delegate = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = "Vidéos, stars, modèles, chaînes…"
        searchController.searchBar.searchBarStyle = .minimal
        searchController.searchBar.showsScopeBar = true
        searchController.searchBar.scopeButtonTitles = ["Vidéos", "Comptes"]
        searchController.searchBar.selectedScopeButtonIndex = 0
        searchController.hidesNavigationBarDuringPresentation = false
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true

        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "slider.horizontal.3"),
                                                            style: .plain,
                                                            target: self,
                                                            action: #selector(onFilterTap))
        navigationItem.rightBarButtonItem?.accessibilityLabel = "Filtres"
    }

    private func setupKindControl() {
        kindContainer.translatesAutoresizingMaskIntoConstraints = false
        kindContainer.clipsToBounds = true
        kindSegmented.translatesAutoresizingMaskIntoConstraints = false
        kindSegmented.selectedSegmentIndex = 0
        kindSegmented.addTarget(self, action: #selector(onKindChanged), for: .valueChanged)
        kindContainer.addSubview(kindSegmented)
        view.addSubview(kindContainer)

        kindHeightConstraint = kindContainer.heightAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            kindContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            kindContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            kindContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            kindHeightConstraint,

            kindSegmented.leadingAnchor.constraint(equalTo: kindContainer.leadingAnchor, constant: 16),
            kindSegmented.trailingAnchor.constraint(equalTo: kindContainer.trailingAnchor, constant: -16),
            kindSegmented.centerYAnchor.constraint(equalTo: kindContainer.centerYAnchor)
        ])
    }

    private func setupCollectionView() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .onDrag
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)
        collectionView.register(ProfileCell.self, forCellWithReuseIdentifier: ProfileCell.reuseID)

        refreshControl.tintColor = ThemeManager.shared.accentColor
        refreshControl.addTarget(self, action: #selector(onRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: kindContainer.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { [weak self] cv, ip, id in
            guard let self = self else { return nil }
            if self.showsVideos {
                let cell = cv.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: ip) as! VideoCell
                if let video = self.videos.first(where: { $0.videoID == id }) { cell.configure(with: video) }
                return cell
            }
            let cell = cv.dequeueReusableCell(withReuseIdentifier: ProfileCell.reuseID, for: ip) as! ProfileCell
            if let profile = self.profiles.first(where: { $0.id == id }) {
                cell.configure(with: profile, kind: profile.kind)
            }
            return cell
        }
    }

    private func setupSuggestions() {
        suggestionsContainer.translatesAutoresizingMaskIntoConstraints = false
        suggestionsContainer.backgroundColor = .systemGroupedBackground
        suggestionsContainer.isHidden = true
        view.addSubview(suggestionsContainer)

        suggestionsTable.translatesAutoresizingMaskIntoConstraints = false
        suggestionsTable.dataSource = self
        suggestionsTable.delegate = self
        suggestionsTable.register(UITableViewCell.self, forCellReuseIdentifier: "SuggestionCell")
        suggestionsTable.backgroundColor = .systemGroupedBackground
        suggestionsTable.keyboardDismissMode = .onDrag
        suggestionsTable.rowHeight = 52
        suggestionsContainer.addSubview(suggestionsTable)

        NSLayoutConstraint.activate([
            suggestionsContainer.topAnchor.constraint(equalTo: kindContainer.bottomAnchor),
            suggestionsContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            suggestionsContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            suggestionsContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            suggestionsTable.topAnchor.constraint(equalTo: suggestionsContainer.topAnchor),
            suggestionsTable.leadingAnchor.constraint(equalTo: suggestionsContainer.leadingAnchor),
            suggestionsTable.trailingAnchor.constraint(equalTo: suggestionsContainer.trailingAnchor),
            suggestionsTable.bottomAnchor.constraint(equalTo: suggestionsContainer.bottomAnchor)
        ])
    }

    private func setupStatusLabel() {
        view.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])
    }

    private func applyPresets() {
        if let index = presetKindIndex {
            setMode(.accounts)
            kindSegmented.selectedSegmentIndex = min(index, kindSegmented.numberOfSegments - 1)
            performSearch(reset: true)
        } else {
            updateScopeUI()
            showEmptyState("Saisissez un terme ou passez sur « Comptes » pour explorer les stars, modèles et chaînes.")
        }
    }

    private func showEmptyState(_ text: String) {
        statusLabel.text = text
        statusLabel.isHidden = false
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] _, env in
            guard let self = self else { return nil }
            if self.showsVideos { return self.videoSection(env: env) }
            return self.profileSection(env: env)
        }
    }

    private func videoSection(env: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let containerWidth = max(320, env.container.effectiveContentSize.width)
        let columns = containerWidth >= 680 ? 3 : 2
        let sectionHorizontalInset: CGFloat = 10
        let itemHorizontalInset: CGFloat = 5
        let cardWidth = floor((containerWidth - sectionHorizontalInset * 2) / CGFloat(columns)) - itemHorizontalInset * 2
        let rowHeight = VideoCell.preferredHeight(forWidth: cardWidth) + 10

        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                                                            heightDimension: .fractionalHeight(1)))
        item.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: itemHorizontalInset, bottom: 5, trailing: itemHorizontalInset)
        let subitems = Array(repeating: item, count: columns)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                         heightDimension: .absolute(rowHeight)),
                                                       subitems: subitems)
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: sectionHorizontalInset, bottom: 24, trailing: sectionHorizontalInset)
        return section
    }

    private func profileSection(env: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let containerWidth = max(320, env.container.effectiveContentSize.width)
        let columns = containerWidth >= 680 ? 5 : 3
        let cardWidth = floor((containerWidth - 20) / CGFloat(columns)) - 10
        let rowHeight = ceil(cardWidth * 0.68 + 68)

        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                                                            heightDimension: .fractionalHeight(1)))
        item.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 5, bottom: 5, trailing: 5)
        let subitems = Array(repeating: item, count: columns)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                         heightDimension: .absolute(rowHeight)),
                                                       subitems: subitems)
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 10, bottom: 24, trailing: 10)
        return section
    }

    private func updateScopeUI() {
        let videos = showsVideos
        kindContainer.isHidden = videos
        kindHeightConstraint.constant = videos ? 0 : 44
        navigationItem.rightBarButtonItem?.isEnabled = videos
        collectionView.setCollectionViewLayout(makeLayout(), animated: false)
    }

    // MARK: - Suggestions (strictly gated by active keyboard editing)

    private func scheduleSuggestions(for text: String) {
        searchTask?.cancel()
        searchTask = nil
        suggestionGeneration += 1
        guard isEditingQuery, searchController.searchBar.isFirstResponder else {
            suggestionsContainer.isHidden = true
            return
        }
        let sGen = suggestionGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self = self,
                  sGen == self.suggestionGeneration,
                  self.isEditingQuery,
                  self.searchController.searchBar.isFirstResponder else { return }
            self.loadSuggestions(for: text, expectedGeneration: sGen)
        }
        searchTask = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func loadSuggestions(for text: String, expectedGeneration: Int) {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.count >= 2 else {
            suggestionSections = []
            suggestionsTable.reloadData()
            suggestionsContainer.isHidden = true
            return
        }

        Task { [weak self] in
            guard let self = self else { return }
            let suggestions = (try? await ModernAPIService.shared.searchSuggestions(query: term)) ?? SearchSuggestions()
            await MainActor.run {
                guard expectedGeneration == self.suggestionGeneration,
                      self.isEditingQuery,
                      self.searchController.searchBar.isFirstResponder else {
                    self.suggestionsContainer.isHidden = true
                    return
                }
                let liveTerm = self.searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard liveTerm == term else { return }
                self.suggestionSections = self.buildSections(from: suggestions)
                self.suggestionsTable.reloadData()
                self.suggestionsContainer.isHidden = self.suggestionSections.isEmpty
            }
        }
    }

    private func buildSections(from suggestions: SearchSuggestions) -> [SuggestionSection] {
        var sections: [SuggestionSection] = []
        let base = AccountSession.shared.activeBaseURL

        let queries = Array(suggestions.queries.prefix(6))
        if !queries.isEmpty {
            sections.append(SuggestionSection(title: "Recherches suggérées", rows: queries.map { .query($0) }))
        }

        var profiles: [ProfileResult] = []
        var seen = Set<String>()
        for item in suggestions.pornstars {
            let key = item.name.lowercased()
            guard seen.insert(key).inserted else { continue }
            let slug = ModernAPIService.extractProfileSlug(from: item.slug) ?? item.slug
            let path = "\(base)/pornstar/\(slug)"
            profiles.append(AccountSession.normalizedSubscription(ProfileResult(
                id: path, name: item.name, kind: .pornstars,
                avatarURL: nil, videoCountText: nil, viewsText: nil, path: path
            )))
        }
        for item in suggestions.models {
            let key = item.name.lowercased()
            guard seen.insert(key).inserted else { continue }
            let slug = ModernAPIService.extractProfileSlug(from: item.slug) ?? item.slug
            let path = "\(base)/model/\(slug)"
            profiles.append(AccountSession.normalizedSubscription(ProfileResult(
                id: path, name: item.name, kind: .models,
                avatarURL: nil, videoCountText: nil, viewsText: nil, path: path
            )))
        }
        if !profiles.isEmpty {
            sections.append(SuggestionSection(title: "Stars et modèles", rows: profiles.prefix(8).map { .profile($0) }))
        }

        let channels = Array(suggestions.channels.prefix(6))
        if !channels.isEmpty {
            let rows = channels.map { item -> ProfileResult in
                let slug = ModernAPIService.extractProfileSlug(from: item.slug) ?? item.slug
                let path = "\(base)/channels/\(slug)"
                return AccountSession.normalizedSubscription(ProfileResult(
                    id: path, name: item.name, kind: .channels,
                    avatarURL: nil, videoCountText: nil, viewsText: nil, path: path
                ))
            }
            sections.append(SuggestionSection(title: "Chaînes", rows: rows.map { .profile($0) }))
        }

        return sections
    }

    // MARK: - Search & Popular Directory

    private func performSearch(reset: Bool) {
        hideSuggestions()
        let term = searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if term.isEmpty && mode == .videos && filters.category == nil {
            currentQuery = ""
            videos = []
            profiles = []
            refreshControl.endRefreshing()
            applySnapshot()
            showEmptyState("Saisissez un terme ou passez sur « Comptes » pour explorer les stars, modèles et chaînes.")
            return
        }

        if reset {
            page = 1
            videos = []
            profiles = []
            lastPageReached = false
            applySnapshot()
        }
        currentQuery = term
        generation += 1
        let gen = generation
        let pageToLoad = page
        let searchMode = mode
        let currentKindIndex = kindIndex
        let kind = kindForIndex(currentKindIndex)
        let activeFilters = filters
        loading = true

        if pageToLoad == 1 {
            showEmptyState("Chargement…")
        } else {
            statusLabel.isHidden = true
        }

        Task { [weak self] in
            guard let self = self else { return }
            do {
                if searchMode == .videos {
                    let found = try await ModernAPIService.shared.searchVideos(query: term, filters: activeFilters, page: pageToLoad)
                    await MainActor.run {
                        guard gen == self.generation, searchMode == self.mode else { return }
                        let known = Set(self.videos.map { $0.videoID })
                        let unique = found.filter { !known.contains($0.videoID) }
                        self.videos.append(contentsOf: unique)
                        self.lastPageReached = found.count < 16 || unique.isEmpty
                        self.finishLoading()
                    }
                } else if term.isEmpty {
                    let found = try await ModernAPIService.shared.popularProfiles(kindIndex: currentKindIndex, page: pageToLoad)
                    await MainActor.run {
                        guard gen == self.generation, searchMode == self.mode, currentKindIndex == self.kindIndex else { return }
                        let known = Set(self.profiles.map { $0.id })
                        let unique = found.filter { !known.contains($0.id) }
                        self.profiles.append(contentsOf: unique)
                        self.lastPageReached = found.count < 16 || unique.isEmpty
                        self.finishLoading()
                    }
                } else {
                    let found: [ProfileResult]
                    if currentKindIndex == 0 {
                        found = await ModernAPIService.shared.searchAllProfiles(query: term, page: pageToLoad)
                    } else {
                        found = (try? await ModernAPIService.shared.searchProfiles(query: term, kind: kind, page: pageToLoad)) ?? []
                    }
                    await MainActor.run {
                        guard gen == self.generation, searchMode == self.mode, currentKindIndex == self.kindIndex else { return }
                        let known = Set(self.profiles.map { $0.id })
                        let unique = found.filter { !known.contains($0.id) }
                        self.profiles.append(contentsOf: unique)
                        self.lastPageReached = found.count < 16 || unique.isEmpty
                        self.finishLoading()
                    }
                }
            } catch {
                await MainActor.run {
                    guard gen == self.generation, searchMode == self.mode else { return }
                    self.finishLoading()
                    if self.videos.isEmpty && self.profiles.isEmpty {
                        self.showEmptyState(error.localizedDescription)
                    }
                }
            }
        }
    }

    private func finishLoading() {
        loading = false
        refreshControl.endRefreshing()
        if !isEditingQuery || !searchController.searchBar.isFirstResponder {
            suggestionsContainer.isHidden = true
        }
        applySnapshot()
        let isEmpty = showsVideos ? videos.isEmpty : profiles.isEmpty
        if isEmpty {
            if showsVideos && currentQuery.isEmpty && filters.category == nil {
                showEmptyState("Saisissez un terme ou passez sur « Comptes » pour explorer les stars, modèles et chaînes.")
            } else {
                showEmptyState(showsVideos
                    ? "Aucun résultat vidéo. Vérifiez la connexion ou changez de terme."
                    : "Aucun profil trouvé.")
            }
        } else {
            statusLabel.isHidden = true
        }
    }

    private func setMode(_ newMode: SearchMode) {
        mode = newMode
        searchController.searchBar.selectedScopeButtonIndex = (newMode == .videos) ? 0 : 1
        suggestionSections = []
        suggestionsTable.reloadData()
        hideSuggestions()
        updateScopeUI()
    }

    private func restartSearch() {
        hideSuggestions()
        page = 1
        videos = []
        profiles = []
        lastPageReached = false
        loading = false
        refreshControl.endRefreshing()
        generation += 1
        applySnapshot()
        if mode == .accounts || !currentQuery.isEmpty || filters.category != nil {
            performSearch(reset: true)
        } else {
            showEmptyState("Saisissez un terme ou passez sur « Comptes » pour explorer les stars, modèles et chaînes.")
        }
    }

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        if showsVideos {
            snapshot.appendItems(videos.map { $0.videoID }, toSection: 0)
        } else {
            snapshot.appendItems(profiles.map { $0.id }, toSection: 0)
        }
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func kindForIndex(_ idx: Int) -> ProfileKind {
        switch idx {
        case 1: return .pornstars
        case 2: return .models
        default: return .channels
        }
    }

    // MARK: - Actions

    @objc private func onKindChanged() {
        ThemeManager.shared.haptic()
        hideSuggestions()
        restartSearch()
    }

    @objc private func onRefresh() {
        let query = searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        currentQuery = query
        if mode == .videos && query.isEmpty && filters.category == nil {
            refreshControl.endRefreshing()
            return
        }
        restartSearch()
    }

    @objc private func onFilterTap() {
        ThemeManager.shared.haptic()
        let sheet = UIAlertController(title: "Filtres", message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Catégorie : \(filters.categoryLabel ?? "Toutes")", style: .default) { [weak self] _ in
            self?.presentCategoryPicker()
        })
        sheet.addAction(UIAlertAction(title: "Tri : \(filters.sort.label)", style: .default) { [weak self] _ in
            self?.presentSortPicker()
        })
        sheet.addAction(UIAlertAction(title: "Durée min : \(filters.minimumDurationMinutes) min", style: .default) { [weak self] _ in
            self?.presentOptions(title: "Durée minimale", options: ["0", "5", "10", "20", "30"]) { value in
                self?.filters.minimumDurationMinutes = Int(value) ?? 0
                self?.performSearch(reset: true)
            }
        })
        sheet.addAction(UIAlertAction(title: "Note min : \(filters.minimumRating)", style: .default) { [weak self] _ in
            self?.presentOptions(title: "Note minimale", options: ["0", "50", "70", "80", "85", "90"]) { value in
                self?.filters.minimumRating = Int(value) ?? 0
                self?.performSearch(reset: true)
            }
        })
        sheet.addAction(UIAlertAction(title: filters.onlyHD ? "HD : activé" : "HD : désactivé", style: .default) { [weak self] _ in
            self?.filters.onlyHD.toggle()
            self?.performSearch(reset: true)
        })
        sheet.addAction(UIAlertAction(title: "Réinitialiser", style: .destructive) { [weak self] _ in
            self?.filters = SearchFilters()
            self?.performSearch(reset: true)
        })
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        sheet.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(sheet, animated: true)
    }

    private func presentSortPicker() {
        presentOptions(title: "Trier par", options: VideoSort.allCases.map { $0.label }) { [weak self] value in
            guard let self = self else { return }
            if let sort = VideoSort.allCases.first(where: { $0.label == value }) {
                self.filters.sort = sort
                self.performSearch(reset: true)
            }
        }
    }

    private func presentOptions(title: String, options: [String], completion: @escaping (String) -> Void) {
        let sheet = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        for option in options {
            sheet.addAction(UIAlertAction(title: option, style: .default) { _ in completion(option) })
        }
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        sheet.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(sheet, animated: true)
    }

    private func presentCategoryPicker() {
        Task { [weak self] in
            guard let self = self else { return }
            let categories = (try? await ModernAPIService.shared.categories()) ?? []
            await MainActor.run {
                let picker = CategoryPickerViewController(categories: categories.map { $0.name },
                                                          selected: self.filters.category)
                picker.onSelect = { [weak self] name in
                    guard let self = self else { return }
                    self.filters.category = name
                    self.filters.categoryLabel = name
                    self.performSearch(reset: true)
                }
                let nav = UINavigationController(rootViewController: picker)
                nav.modalPresentationStyle = .pageSheet
                if #available(iOS 15.0, *) {
                    nav.sheetPresentationController?.detents = [.medium(), .large()]
                    nav.sheetPresentationController?.prefersGrabberVisible = true
                }
                self.present(nav, animated: true)
            }
        }
    }

    private func hideSuggestions() {
        isEditingQuery = false
        searchTask?.cancel()
        searchTask = nil
        suggestionGeneration += 1
        suggestionsContainer.isHidden = true
    }

    private func presentVideo(_ video: Video) {
        let detail = VideoDetailViewController()
        detail.video = video
        detail.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            detail.sheetPresentationController?.detents = [.large()]
            detail.sheetPresentationController?.prefersGrabberVisible = true
            detail.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(detail, animated: true)
    }

    private func presentProfile(_ profile: ProfileResult) {
        let detail = ProfileDetailViewController()
        detail.profile = profile
        detail.kind = profile.kind
        detail.initialSubscribedState = AccountSession.shared.knownSubscriptionState(for: profile)
        detail.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            detail.sheetPresentationController?.detents = [.large()]
            detail.sheetPresentationController?.prefersGrabberVisible = true
            detail.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(detail, animated: true)
    }
}

extension SearchViewController: UISearchControllerDelegate, UISearchBarDelegate {
    func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) {
        isEditingQuery = true
        let text = searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if text.isEmpty {
            suggestionsContainer.isHidden = true
        } else if videos.isEmpty && profiles.isEmpty && !suggestionSections.isEmpty {
            suggestionsContainer.isHidden = false
        }
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        guard searchBar.isFirstResponder else { return }
        isEditingQuery = true
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            suggestionSections = []
            suggestionsTable.reloadData()
            suggestionsContainer.isHidden = true
            searchTask?.cancel()
            suggestionGeneration += 1
            return
        }
        scheduleSuggestions(for: trimmed)
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        hideSuggestions()
        searchBar.resignFirstResponder()
        performSearch(reset: true)
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        hideSuggestions()
        if mode == .accounts {
            searchBar.text = ""
            currentQuery = ""
            restartSearch()
        }
    }

    func willDismissSearchController(_ searchController: UISearchController) {
        hideSuggestions()
    }

    func searchBar(_ searchBar: UISearchBar, selectedScopeButtonIndexDidChange selectedScope: Int) {
        ThemeManager.shared.haptic()
        hideSuggestions()
        mode = (selectedScope == 0) ? .videos : .accounts
        updateScopeUI()
        let text = searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        currentQuery = text
        restartSearch()
    }
}

extension SearchViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return }
        ThemeManager.shared.haptic()
        if showsVideos {
            if let video = videos.first(where: { $0.videoID == id }) { presentVideo(video) }
        } else if let profile = profiles.first(where: { $0.id == id }) {
            presentProfile(profile)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        guard !loading, !lastPageReached else { return }
        if showsVideos && currentQuery.isEmpty && filters.category == nil { return }
        guard scrollView.contentSize.height > scrollView.bounds.height else { return }
        let threshold = scrollView.contentSize.height - scrollView.bounds.height - 300
        if scrollView.contentOffset.y > threshold {
            page += 1
            performSearch(reset: false)
        }
    }
}

extension SearchViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int { suggestionSections.count }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        suggestionSections[section].title
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        suggestionSections[section].rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "SuggestionCell", for: indexPath)
        let row = suggestionSections[indexPath.section].rows[indexPath.row]
        var config = cell.defaultContentConfiguration()
        config.textProperties.adjustsFontForContentSizeCategory = true
        config.textProperties.font = .preferredFont(forTextStyle: .body)
        switch row {
        case .query(let text):
            config.text = text
            config.image = UIImage(systemName: "magnifyingglass")
            config.imageProperties.tintColor = .secondaryLabel
        case .profile(let profile):
            config.text = profile.name
            config.secondaryText = profile.kind.label
            config.image = UIImage(systemName: profile.kind.systemImage)
            config.imageProperties.tintColor = ThemeManager.shared.accentColor
        }
        cell.contentConfiguration = config
        cell.backgroundColor = .secondarySystemGroupedBackground
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section < suggestionSections.count,
              indexPath.row < suggestionSections[indexPath.section].rows.count else { return }
        ThemeManager.shared.haptic()
        let row = suggestionSections[indexPath.section].rows[indexPath.row]
        hideSuggestions()
        searchController.searchBar.resignFirstResponder()

        switch row {
        case .query(let text):
            searchController.searchBar.text = text
            setMode(.videos)
            performSearch(reset: true)
        case .profile(let profile):
            presentProfile(profile)
        }
    }
}

final class CategoryPickerViewController: UITableViewController {
    private let categories: [String]
    private let selected: String?
    var onSelect: ((String?) -> Void)?

    init(categories: [String], selected: String?) {
        self.categories = ["Toutes"] + categories
        self.selected = selected
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Catégorie"
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Fermer", style: .done, target: self, action: #selector(close))
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "CategoryCell")
    }

    @objc private func close() { dismiss(animated: true) }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        categories.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "CategoryCell", for: indexPath)
        let name = categories[indexPath.row]
        var config = cell.defaultContentConfiguration()
        config.text = name
        cell.contentConfiguration = config
        let isSelected = (name == "Toutes" && selected == nil) || name == selected
        cell.accessoryType = isSelected ? .checkmark : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let name = categories[indexPath.row]
        onSelect?(name == "Toutes" ? nil : name)
        dismiss(animated: true)
    }
}

extension SearchViewController: UICollectionViewDataSourcePrefetching {
    func collectionView(_ cv: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths {
            guard let id = dataSource.itemIdentifier(for: ip) else { continue }
            if showsVideos {
                if let video = videos.first(where: { $0.videoID == id }),
                   let url = VideoCell.rankedThumbnailURLs(for: video).first {
                    NativeImageLoader.shared.prefetch(with: url)
                }
            } else {
                if let profile = profiles.first(where: { $0.id == id }),
                   let raw = profile.avatarURL,
                   let url = URL(string: raw) {
                    NativeImageLoader.shared.prefetch(with: url)
                }
            }
        }
    }
}
