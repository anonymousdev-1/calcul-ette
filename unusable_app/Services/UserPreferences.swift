//
//  UserPreferences.swift
//  unusable_app
//
//  V28: Simple preferences - zero dependencies
//

import Foundation

final class UserPreferences {
    static let shared = UserPreferences()
    private init() {}
    
    var userPin: String? {
        get { UserDefaults.standard.string(forKey: "userPin") }
        set { UserDefaults.standard.set(newValue, forKey: "userPin") }
    }
    
    var starToFind: String? {
        get { UserDefaults.standard.string(forKey: "starToFind") }
        set { UserDefaults.standard.set(newValue, forKey: "starToFind") }
    }
    
    var themeMode: String {
        get { UserDefaults.standard.string(forKey: "themeMode") ?? "system" }
        set { UserDefaults.standard.set(newValue, forKey: "themeMode") }
    }
    
    enum PinType { case newPin, auth }
}