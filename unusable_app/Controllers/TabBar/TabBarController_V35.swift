//
//  TabBarController_V35.swift
//  unusable_app
//
//  V35: Streamlined 3-tab native HIG Tab Bar:
//    1. Accueil (Tendances & découverte)
//    2. Recherche (Vidéos + Comptes : Tous, Stars, Modèles, Chaînes)
//    3. Compte (Favoris, Historique, Playlists, Abonnements)
//  Removes redundant `Favoris` and `Stars` tabs per user feedback.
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
        // 1. Accueil (index 0)
        let home = HomeViewController()
        home.tabBarItem = UITabBarItem(title: "Accueil",
                                       image: UIImage(systemName: "house"),
                                       selectedImage: UIImage(systemName: "house.fill"))
        let homeNav = UINavigationController(rootViewController: home)
        homeNav.navigationBar.prefersLargeTitles = false
        homeNav.navigationBar.isHidden = true

        // 2. Recherche (index 1 — Vidéos + Comptes/Stars/Modèles/Chaînes)
        let search = SearchViewController()
        search.embedded = true
        search.screenTitle = "Recherche"
        search.autoSearchStarOnAppear = true
        search.tabBarItem = UITabBarItem(title: "Recherche",
                                         image: UIImage(systemName: "magnifyingglass"),
                                         selectedImage: UIImage(systemName: "magnifyingglass"))
        let searchNav = UINavigationController(rootViewController: search)
        searchNav.navigationBar.prefersLargeTitles = false

        // 3. Compte (index 2 — Favoris, Historique, Playlists, Abonnements)
        let account = AccountTabsViewController()
        account.screenTitle = "Compte"
        account.tabBarItem = UITabBarItem(title: "Compte",
                                          image: UIImage(systemName: "person"),
                                          selectedImage: UIImage(systemName: "person.fill"))
        let accountNav = UINavigationController(rootViewController: account)
        accountNav.navigationBar.prefersLargeTitles = false

        setViewControllers([homeNav, searchNav, accountNav], animated: false)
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
