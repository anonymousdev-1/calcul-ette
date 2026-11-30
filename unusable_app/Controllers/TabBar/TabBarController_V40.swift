//
//  TabBarController_V40.swift
//  unusable_app
//
//  V39: 5-tab native Apple HIG Tab Bar:
//    0. Accueil      (Tendances & découverte — rangées horizontales)
//    1. Suggestions  (Vidéos recommandées empilées verticalement, défilement infini vers le bas)
//    2. Shorties     (Lecteur plein écran vertical, défilement infini)
//    3. Recherche    (Vidéos + Comptes : Tous, Stars, Modèles, Chaînes)
//    4. Compte       (Favoris, Historique, Playlists, Abonnements)
//  Paramètres : accessibles via l'icône ⚙︎ dans l'en-tête d'Accueil et dans Compte.
//

import UIKit

final class TabBarController: UITabBarController, UITabBarControllerDelegate {

    static let homeIndex = 0
    static let suggestionsIndex = 1
    static let shortiesIndex = 2
    static let searchIndex = 3
    static let accountIndex = 4

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        setupTabs()
        setupAppearance()
        AccountSession.shared.bootstrapOnLaunch()
        HLSCacheProxy.shared.start()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onWillEnterForeground),
                                               name: UIApplication.willEnterForegroundNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onSettingsChanged),
                                               name: .didUpdateAppSettings,
                                               object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override var childForStatusBarStyle: UIViewController? {
        selectedViewController
    }

    @objc private func onWillEnterForeground() {
        AccountSession.shared.ensureFreshCookies()
        HLSCacheProxy.shared.start()
    }

    @objc private func onSettingsChanged() {
        setupAppearance()
    }

    private func setupTabs() {
        // 0. Accueil
        let home = HomeViewController()
        home.tabBarItem = UITabBarItem(title: "Accueil",
                                       image: UIImage(systemName: "house"),
                                       selectedImage: UIImage(systemName: "house.fill"))
        let homeNav = UINavigationController(rootViewController: home)
        homeNav.navigationBar.prefersLargeTitles = false
        homeNav.navigationBar.isHidden = true

        // 1. Suggestions (miniatures empilées, défilement vertical infini)
        let suggestions = SuggestionsViewController()
        suggestions.tabBarItem = UITabBarItem(title: "Suggestions",
                                              image: UIImage(systemName: "rectangle.stack"),
                                              selectedImage: UIImage(systemName: "rectangle.stack.fill"))
        let suggestionsNav = UINavigationController(rootViewController: suggestions)
        suggestionsNav.navigationBar.prefersLargeTitles = false
        suggestionsNav.navigationBar.isHidden = true

        // 2. Shorties (plein écran vertical)
        let shorties = ShortiesViewController()
        shorties.tabBarItem = UITabBarItem(title: "Shorties",
                                           image: UIImage(systemName: "play.rectangle.on.rectangle"),
                                           selectedImage: UIImage(systemName: "play.rectangle.on.rectangle.fill"))
        let shortiesNav = UINavigationController(rootViewController: shorties)
        shortiesNav.navigationBar.prefersLargeTitles = false
        shortiesNav.navigationBar.isHidden = true

        // 3. Recherche
        let search = SearchViewController()
        search.embedded = true
        search.screenTitle = "Recherche"
        search.autoSearchStarOnAppear = true
        search.tabBarItem = UITabBarItem(title: "Recherche",
                                         image: UIImage(systemName: "magnifyingglass"),
                                         selectedImage: UIImage(systemName: "magnifyingglass"))
        let searchNav = UINavigationController(rootViewController: search)
        searchNav.navigationBar.prefersLargeTitles = false

        // 4. Compte (+ ⚙︎ Paramètres dans la barre de navigation)
        let account = AccountTabsViewController()
        account.screenTitle = "Compte"
        account.tabBarItem = UITabBarItem(title: "Compte",
                                          image: UIImage(systemName: "person"),
                                          selectedImage: UIImage(systemName: "person.fill"))
        let accountNav = UINavigationController(rootViewController: account)
        accountNav.navigationBar.prefersLargeTitles = false

        setViewControllers([homeNav, suggestionsNav, shortiesNav, searchNav, accountNav], animated: false)
        tabBar.isHidden = false
    }

    private var isShortiesSelected: Bool {
        selectedIndex == TabBarController.shortiesIndex
    }

    private func setupAppearance() {
        let appearance = UITabBarAppearance()
        let selectedColor = ThemeManager.shared.accentColor
        let unselectedColor: UIColor

        if isShortiesSelected {
            appearance.configureWithOpaqueBackground()
            appearance.backgroundColor = .black
            appearance.shadowColor = UIColor.white.withAlphaComponent(0.08)
            unselectedColor = UIColor.white.withAlphaComponent(0.6)
        } else {
            appearance.configureWithDefaultBackground()
            unselectedColor = UIColor.secondaryLabel
        }

        for itemAppearance in [appearance.stackedLayoutAppearance,
                               appearance.inlineLayoutAppearance,
                               appearance.compactInlineLayoutAppearance] {
            itemAppearance.selected.iconColor = selectedColor
            itemAppearance.selected.titleTextAttributes = [.foregroundColor: selectedColor]
            itemAppearance.normal.iconColor = unselectedColor
            itemAppearance.normal.titleTextAttributes = [.foregroundColor: unselectedColor]
        }

        tabBar.standardAppearance = appearance
        if #available(iOS 15.0, *) {
            tabBar.scrollEdgeAppearance = appearance
        }

        tabBar.tintColor = selectedColor
        tabBar.unselectedItemTintColor = unselectedColor
        setNeedsStatusBarAppearanceUpdate()
    }

    // MARK: - UITabBarControllerDelegate

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        setupAppearance()
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        if selectedViewController === viewController,
           let nav = viewController as? UINavigationController,
           let root = nav.topViewController {
            ThemeManager.shared.haptic(.light)
            if let home = root as? HomeViewController {
                home.scrollToTopIfPossible()
            } else if let suggestions = root as? SuggestionsViewController {
                suggestions.scrollToTopIfPossible()
            } else if let shorties = root as? ShortiesViewController {
                shorties.scrollToTopIfPossible()
            } else if let search = root as? SearchViewController {
                search.scrollToTopIfPossible()
            } else if let account = root as? AccountTabsViewController {
                account.scrollToTopIfPossible()
            } else if let tableVC = root as? UITableViewController, tableVC.isViewLoaded {
                let topY = -tableVC.tableView.adjustedContentInset.top
                if tableVC.tableView.contentOffset.y > topY {
                    tableVC.tableView.setContentOffset(CGPoint(x: 0, y: topY), animated: true)
                }
            }
        }
        return true
    }
}
