//
//  TabBarController.swift
//  unusable_app
//
//  V28: Native HIG-compliant Tab Bar - 5 tabs, SF Symbols
//

import UIKit

final class TabBarController: UITabBarController {
    override func viewDidLoad() {
        super.viewDidLoad()
        setupTabs()
        setupAppearance()
        checkSessionOnLaunch()
    }
    
    private func setupTabs() {
        // 1. Home - Trending sections
        let home = HomeViewController()
        home.tabBarItem = UITabBarItem(title: "Accueil", image: UIImage(systemName: "house.fill"), selectedImage: UIImage(systemName: "house.fill"))
        let homeNav = UINavigationController(rootViewController: home)
        homeNav.navigationBar.prefersLargeTitles = false
        homeNav.navigationBar.isHidden = true
        
        // 2. Search - Native search with autocomplete
        let search = SearchViewController()
        search.embedded = true
        search.screenTitle = "Recherche"
        search.autoSearchStarOnAppear = true
        search.tabBarItem = UITabBarItem(title: "Recherche", image: UIImage(systemName: "magnifyingglass"), selectedImage: UIImage(systemName: "magnifyingglass"))
        let searchNav = UINavigationController(rootViewController: search)
        searchNav.navigationBar.prefersLargeTitles = false
        
        // 3. Favorites - Native account section
        let favorites = AccountTabsViewController()
        favorites.presetSectionIndex = 0
        favorites.screenTitle = "Favoris"
        favorites.tabBarItem = UITabBarItem(title: "Favoris", image: UIImage(systemName: "heart.fill"), selectedImage: UIImage(systemName: "heart.fill"))
        let favNav = UINavigationController(rootViewController: favorites)
        favNav.navigationBar.prefersLargeTitles = false
        
        // 4. Stars - Search preset to stars
        let stars = SearchViewController()
        stars.embedded = true
        stars.screenTitle = "Stars"
        stars.presetKindIndex = 1
        stars.tabBarItem = UITabBarItem(title: "Stars", image: UIImage(systemName: "star.fill"), selectedImage: UIImage(systemName: "star.fill"))
        let starsNav = UINavigationController(rootViewController: stars)
        starsNav.navigationBar.prefersLargeTitles = false
        
        // 5. Account - Full account management
        let account = AccountTabsViewController()
        account.screenTitle = "Compte"
        account.tabBarItem = UITabBarItem(title: "Compte", image: UIImage(systemName: "person.fill"), selectedImage: UIImage(systemName: "person.fill"))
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
        tabBar.scrollEdgeAppearance = appearance
        if #available(iOS 15.0, *) { tabBar.standardAppearance = appearance; tabBar.scrollEdgeAppearance = appearance }
        
        tabBar.tintColor = .systemOrange
        tabBar.unselectedItemTintColor = .secondaryLabel
    }
    
    private func checkSessionOnLaunch() {
        AccountSession.shared.hasSessionCookies { [weak self] hasCookies in
            guard let self = self else { return }
            if !hasCookies {
                AccountSession.shared.isLoggedIn = false
            }
            if AccountSession.shared.isLoggedIn {
                AccountSession.shared.syncWebViewCookiesToHTTP {
                    AccountSession.shared.refreshUsername {
                        AccountSession.shared.copyCookiesToWebView()
                        AccountSession.shared.persistSessionCookies(completion: nil)
                    }
                }
            }
        }
    }
}