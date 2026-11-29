//
//  TabBarController_V34.swift
//  unusable_app
//
//  V34: Native HIG-compliant Tab Bar — uses AccountSession.bootstrapOnLaunch()
//  without destructive WKWebsiteDataStore cookie overwrites.
//

import UIKit

final class TabBarController: UITabBarController {
    override func viewDidLoad() {
        super.viewDidLoad()
        setupTabs()
        setupAppearance()
        AccountSession.shared.bootstrapOnLaunch()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onWillEnterForeground),
                                               name: UIApplication.willEnterForegroundNotification,
                                               object: nil)
    }

    @objc private func onWillEnterForeground() {
        AccountSession.shared.ensureFreshCookies()
    }

    private func setupTabs() {
        // 1. Accueil
        let home = HomeViewController()
        home.tabBarItem = UITabBarItem(title: "Accueil",
                                       image: UIImage(systemName: "house"),
                                       selectedImage: UIImage(systemName: "house.fill"))
        let homeNav = UINavigationController(rootViewController: home)
        homeNav.navigationBar.prefersLargeTitles = false
        homeNav.navigationBar.isHidden = true

        // 2. Recherche
        let search = SearchViewController()
        search.embedded = true
        search.screenTitle = "Recherche"
        search.autoSearchStarOnAppear = true
        search.tabBarItem = UITabBarItem(title: "Recherche",
                                         image: UIImage(systemName: "magnifyingglass"),
                                         selectedImage: UIImage(systemName: "magnifyingglass"))
        let searchNav = UINavigationController(rootViewController: search)
        searchNav.navigationBar.prefersLargeTitles = false

        // 3. Favoris
        let favorites = AccountTabsViewController()
        favorites.presetSectionIndex = 0
        favorites.screenTitle = "Favoris"
        favorites.tabBarItem = UITabBarItem(title: "Favoris",
                                            image: UIImage(systemName: "heart"),
                                            selectedImage: UIImage(systemName: "heart.fill"))
        let favNav = UINavigationController(rootViewController: favorites)
        favNav.navigationBar.prefersLargeTitles = false

        // 4. Stars
        let stars = SearchViewController()
        stars.embedded = true
        stars.screenTitle = "Stars"
        stars.presetKindIndex = 1
        stars.tabBarItem = UITabBarItem(title: "Stars",
                                        image: UIImage(systemName: "star"),
                                        selectedImage: UIImage(systemName: "star.fill"))
        let starsNav = UINavigationController(rootViewController: stars)
        starsNav.navigationBar.prefersLargeTitles = false

        // 5. Compte
        let account = AccountTabsViewController()
        account.screenTitle = "Compte"
        account.tabBarItem = UITabBarItem(title: "Compte",
                                          image: UIImage(systemName: "person"),
                                          selectedImage: UIImage(systemName: "person.fill"))
        let accountNav = UINavigationController(rootViewController: account)
        accountNav.navigationBar.prefersLargeTitles = false

        setViewControllers([homeNav, searchNav, favNav, starsNav, accountNav], animated: false)
        tabBar.isHidden = false
    }

    private func setupAppearance() {
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = .systemBackground
        appearance.shadowColor = .separator

        let selectedColor = UIColor.systemOrange
        let unselectedColor = UIColor.secondaryLabel

        appearance.stackedLayoutAppearance.selected.iconColor = selectedColor
        appearance.stackedLayoutAppearance.selected.titleTextAttributes = [.foregroundColor: selectedColor]
        appearance.stackedLayoutAppearance.normal.iconColor = unselectedColor
        appearance.stackedLayoutAppearance.normal.titleTextAttributes = [.foregroundColor: unselectedColor]

        tabBar.standardAppearance = appearance
        if #available(iOS 15.0, *) {
            tabBar.scrollEdgeAppearance = appearance
        }

        tabBar.tintColor = .systemOrange
        tabBar.unselectedItemTintColor = .secondaryLabel
    }
}
