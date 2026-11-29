//
//  AccountSession.swift
//  unusable_app
//
//  V28: Native login flow - zero dependencies
//  - Homepage → CSRF token + autocomplete token
//  - POST /front/authenticate with credentials
//  - Immediate cookie copy to WKWebView (main thread)
//  - Session→persistent cookies (5 years)
//  - Password never stored
//

import Foundation
import WebKit

final class AccountSession {
    static let shared = AccountSession()
    
    private let loggedInKey = "accountLoggedIn"
    private let usernameKey = "accountUsername"
    private let autocompleteTokenKey = "autocompleteToken"
    
    let loginURL = "https://www.pornhub.com/"
    let playlistsURL = "https://www.pornhub.com/playlists"
    
    var isLoggedIn: Bool {
        get { UserDefaults.standard.bool(forKey: loggedInKey) }
        set { UserDefaults.standard.set(newValue, forKey: loggedInKey) }
    }
    
    var accountUsername: String {
        get { UserDefaults.standard.string(forKey: usernameKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: usernameKey) }
    }
    
    var autocompleteToken: String? {
        get { UserDefaults.standard.string(forKey: autocompleteTokenKey) }
        set { UserDefaults.standard.set(newValue, forKey: autocompleteTokenKey) }
    }
    
    func videoURL(for videoID: String) -> String {
        "https://www.pornhub.com/view_video.php?viewkey=\(videoID)"
    }
    
    private let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"
    
    private func formEncode(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
    
    func login(username: String, password: String, completion: @escaping (Bool, String) -> Void) {
        guard let url = URL(string: loginURL), let host = url.host else {
            finish(false, "Invalid URL", completion); return
        }
        
        HTTPCookieStorage.shared.cookieAcceptPolicy = .always
        let session = URLSession.shared
        
        session.dataTask(with: URLRequest(url: url)) { data, _, error in
            guard error == nil, let data = data,
                  let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                self.finish(false, "Failed to load login page", completion); return
            }
            
            let csrfPattern = "token\\s*=\\s*\"([^\"]+)\""
            guard let regex = try? NSRegularExpression(pattern: csrfPattern),
                  let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  let range = Range(match.range(at: 1), in: html) else {
                self.finish(false, "CSRF token not found", completion); return
            }
            let csrfToken = String(html[range])
            
            // Extract autocomplete token
            let autoPattern = "data-autocomplete=\"token=([^&\"']+)"
            if let autoRegex = try? NSRegularExpression(pattern: autoPattern),
               let match = autoRegex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               let range = Range(match.range(at: 1), in: html) {
                self.autocompleteToken = String(html[range])
            }
            
            guard let authURL = URL(string: "https://\(host)/front/authenticate") else {
                self.finish(false, "Invalid auth URL", completion); return
            }
            
            let fields = [
                "from": "pc_login_modal_%3Ahomepage_redesign",
                "username": self.formEncode(username),
                "password": self.formEncode(password),
                "token": self.formEncode(csrfToken),
                "remember_me": "on", "redirect": "", "user_id": "",
                "intended_action": "", "taste_profile": ""
            ]
            let body = fields.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
            
            var req = URLRequest(url: authURL)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.setValue(self.userAgent, forHTTPHeaderField: "User-Agent")
            req.httpBody = body.data(using: .utf8)
            
            session.dataTask(with: req) { data, resp, err in
                guard err == nil, let data = data else {
                    self.finish(false, "Request failed", completion); return
                }
                if let http = resp as? HTTPURLResponse { print("[Auth] Status: \(http.statusCode)") }
                if let s = String(data: data, encoding: .utf8) { print("[Auth] Response: \(s.prefix(500))") }
                
                var ok = false, msg = "Failed"
                if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                    if let f = json["success"] as? Int { ok = f == 1 }
                    else if let f = json["success"] as? Bool { ok = f }
                    else if let f = json["success"] as? String { ok = f == "1" }
                    if let t = json["message"] as? String, !t.isEmpty { msg = t }
                    if let n = json["username"] as? String, !n.isEmpty { self.accountUsername = n }
                }
                guard ok else { self.finish(false, msg, completion); return }
                
                self.isLoggedIn = true
                self.finish(true, "", completion)
                
                DispatchQueue.main.async {
                    self.copyCookiesToWebView()
                    self.persistSessionCookies(completion: nil)
                    NotificationCenter.default.post(name: .didUpdateAccountSession, object: nil)
                }
            }.resume()
        }.resume()
    }
    
    var autocompleteToken: String? {
        get { UserDefaults.standard.string(forKey: "autocompleteToken") }
        set { UserDefaults.standard.set(newValue, forKey: "autocompleteToken") }
    }
    
    private func finish(_ ok: Bool, _ msg: String, _ cb: @escaping (Bool, String) -> Void) {
        DispatchQueue.main.async { cb(ok, msg) }
    }
    
    private func copyCookiesToWebView() {
        let cookies = HTTPCookieStorage.shared.cookies ?? []
        let store = WKWebsiteDataStore.default().httpCookieStore
        for c in cookies { store.setCookie(c, completionHandler: nil) }
    }
    
    func persistSessionCookies(completion: (() -> Void)? = nil) {
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { cookies in
            var converted: [HTTPCookie] = []
            for c in cookies where c.isSessionOnly {
                guard var p = c.properties else { continue }
                p[.expires] = Date().addingTimeInterval(60*60*24*365*5)
                if let pc = HTTPCookie(properties: p) { converted.append(pc) }
            }
            guard !converted.isEmpty else { completion?(); return }
            
            let dg = DispatchGroup()
            for c in cookies where c.isSessionOnly { dg.enter(); store.delete(c) { dg.leave() } }
            dg.notify(queue: .main) {
                let sg = DispatchGroup()
                for c in converted { sg.enter(); store.setCookie(c) { sg.leave() } }
                sg.notify(queue: .main) { completion?() }
            }
        }
    }
    
    func hasSessionCookies(completion: @escaping (Bool) -> Void) {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            let host = URL(string: self.loginURL)?.host ?? ""
            completion(cookies.contains { host.hasSuffix($0.domain) })
        }
    }
    
    func logout(completion: (() -> Void)? = nil) {
        isLoggedIn = false
        autocompleteToken = nil
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { cookies in
            let g = DispatchGroup()
            for c in cookies { g.enter(); store.delete(c) { g.leave() } }
            g.notify(queue: .main) { completion?() }
        }
    }
}

extension Notification.Name {
    static let didUpdateAccountSession = Notification.Name("didUpdateAccountSession")
}