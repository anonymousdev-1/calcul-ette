//
//  TabBarController_V36.swift
//  unusable_app
//
//  V36: 4-tab native Apple HIG Tab Bar:
//    1. Accueil (Tendances & découverte)
//    2. Recherche (Vidéos + Comptes : Tous, Stars, Modèles, Chaînes)
//    3. Compte (Favoris, Historique, Playlists, Abonnements)
//    4. Paramètres (Code d'accès + Calculatrice leurre, Lecture, Affichage, Cache, Compte)
//

import UIKit

final class TabBarController: UITabBarController, UITabBarControllerDelegate {
    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        setupTabs()
        setupAppearance()
        AccountSession.shared.bootstrapOnLaunch()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onWillEnterForeground),
                                               name: UIApplication.willEnterForegroundNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onSettingsChanged),
                                               name: .didUpdateAppSettings,
                                               object: nil)
    }

    @objc private func onWillEnterForeground() {
        AccountSession.shared.ensureFreshCookies()
    }

    @objc private func onSettingsChanged() {
        setupAppearance()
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

        // 2. Recherche (index 1)
        let search = SearchViewController()
        search.embedded = true
        search.screenTitle = "Recherche"
        search.autoSearchStarOnAppear = true
        search.tabBarItem = UITabBarItem(title: "Recherche",
                                         image: UIImage(systemName: "magnifyingglass"),
                                         selectedImage: UIImage(systemName: "magnifyingglass"))
        let searchNav = UINavigationController(rootViewController: search)
        searchNav.navigationBar.prefersLargeTitles = false

        // 3. Compte (index 2)
        let account = AccountTabsViewController()
        account.screenTitle = "Compte"
        account.tabBarItem = UITabBarItem(title: "Compte",
                                          image: UIImage(systemName: "person"),
                                          selectedImage: UIImage(systemName: "person.fill"))
        let accountNav = UINavigationController(rootViewController: account)
        accountNav.navigationBar.prefersLargeTitles = false

        // 4. Paramètres (index 3)
        let settings = SettingsViewController_V36()
        settings.tabBarItem = UITabBarItem(title: "Paramètres",
                                           image: UIImage(systemName: "gearshape"),
                                           selectedImage: UIImage(systemName: "gearshape.fill"))
        let settingsNav = UINavigationController(rootViewController: settings)
        settingsNav.navigationBar.prefersLargeTitles = true

        setViewControllers([homeNav, searchNav, accountNav, settingsNav], animated: false)
        tabBar.isHidden = false
    }

    private func setupAppearance() {
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()

        let selectedColor = ThemeManager.shared.accentColor
        let unselectedColor = UIColor.secondaryLabel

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
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        if selectedViewController === viewController,
           let nav = viewController as? UINavigationController,
           let root = nav.topViewController {
            ThemeManager.shared.haptic(.light)
            if let home = root as? HomeViewController {
                home.scrollToTopIfPossible()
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
