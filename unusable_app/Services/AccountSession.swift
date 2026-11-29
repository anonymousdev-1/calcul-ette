//
//  AccountSession.swift
//  unusable_app
//
//  V28: Native login flow - zero dependencies
//  - Homepage → hidden form fields (CSRF token, from, redirect)
//  - POST /front/authenticate with form-urlencoded credentials
//  - Success only when the JSON says success=1
//  - Cookies copied to WKWebView and kept in HTTPCookieStorage
//  - Password never stored, never logged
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
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private func hiddenFields(in html: String) -> [String: String] {
        var fields: [String: String] = [:]
        let pattern = "<input[^>]*type=\"hidden\"[^>]*>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return fields }
        let ns = html as NSString
        for m in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: m.range)
            guard let name = attribute("name", in: tag), let value = attribute("value", in: tag) else { continue }
            fields[name] = value
        }
        return fields
    }

    private func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "\\b" + name + "\\s*=\\s*\"([^\"]*)\""
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)),
              let r = Range(m.range(at: 1), in: tag) else { return nil }
        return String(tag[r])
    }

    private func firstGroup(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    // MARK: - Login

    func login(identifier: String, password: String, completion: @escaping (Bool, String) -> Void) {
        guard let url = URL(string: loginURL), let host = url.host else {
            finish(false, "URL invalide", completion); return
        }

        HTTPCookieStorage.shared.cookieAcceptPolicy = .always
        let session = URLSession.shared

        var pageRequest = URLRequest(url: url)
        pageRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        pageRequest.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        session.dataTask(with: pageRequest) { data, _, error in
            guard error == nil, let data = data,
                  let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                self.finish(false, "Impossible de charger la page de connexion", completion); return
            }

            // Autocomplete token, used later by the search suggestions endpoint.
            if let auto = self.firstGroup("data-autocomplete=\"token=([^&\"']+)", in: html) {
                self.autocompleteToken = auto
            }

            // The login form carries a long CSRF token; the short JS token is not valid for auth.
            var fields = self.hiddenFields(in: html)
            if fields["token"] == nil,
               let token = self.firstGroup("token\\s*=\\s*\"([^\"]+)\"", in: html) {
                fields["token"] = token
            }
            guard let csrfToken = fields["token"], !csrfToken.isEmpty else {
                self.finish(false, "Jeton de sécurité introuvable", completion); return
            }

            var payload: [(String, String)] = [
                ("from", fields["from"] ?? "pc_login_modal_:index"),
                ("username", identifier),
                ("password", password),
                ("token", csrfToken),
                ("remember_me", "on"),
                ("redirect", fields["redirect"] ?? ""),
                ("user_id", fields["user_id"] ?? ""),
                ("intended_action", fields["intended_action"] ?? "")
            ]
            if let taste = fields["taste_profile"], !taste.isEmpty {
                payload.append(("taste_profile", taste))
            }

            let body = payload.map { "\(self.formEncode($0.0))=\(self.formEncode($0.1))" }.joined(separator: "&")
            guard let authURL = URL(string: "https://\(host)/front/authenticate") else {
                self.finish(false, "URL d'authentification invalide", completion); return
            }

            var req = URLRequest(url: authURL)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
            req.setValue(self.userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(self.loginURL, forHTTPHeaderField: "Referer")
            req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            req.httpBody = body.data(using: .utf8)

            session.dataTask(with: req) { data, _, err in
                guard err == nil, let data = data else {
                    self.finish(false, "Requête de connexion échouée", completion); return
                }

                var ok = false
                var message = "Connexion refusée"
                var resolvedName = ""
                if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                    if let f = json["success"] as? Int { ok = f == 1 }
                    else if let f = json["success"] as? Bool { ok = f }
                    else if let f = json["success"] as? String { ok = (f == "1" || f.lowercased() == "true") }
                    if let t = json["message"] as? String, !t.isEmpty { message = t }
                    if let n = json["username"] as? String, !n.isEmpty { resolvedName = n }
                }
                guard ok else { self.finish(false, message, completion); return }

                // A successful POST sets the session cookies in HTTPCookieStorage.
                self.isLoggedIn = true
                if resolvedName.isEmpty, !identifier.contains("@") {
                    resolvedName = identifier
                }
                if !resolvedName.isEmpty { self.accountUsername = resolvedName }
                self.finishLogin(resolvedName: resolvedName, completion: completion)
            }.resume()
        }.resume()
    }

    private func finishLogin(resolvedName: String, completion: @escaping (Bool, String) -> Void) {
        DispatchQueue.main.async {
            self.copyCookiesToWebView {
                self.persistSessionCookies {
                    if resolvedName.isEmpty || self.accountUsername.isEmpty {
                        self.resolveUsername { _ in
                            NotificationCenter.default.post(name: .didUpdateAccountSession, object: nil)
                            completion(true, "")
                        }
                    } else {
                        NotificationCenter.default.post(name: .didUpdateAccountSession, object: nil)
                        completion(true, "")
                    }
                }
            }
        }
    }

    private func resolveUsername(completion: @escaping (String) -> Void) {
        guard let url = URL(string: loginURL) else { completion(""); return }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            var name = ""
            if let data = data, let html = String(data: data, encoding: .utf8) {
                let patterns = [
                    "data-username=\"([^\"]+)\"",
                    "href=\"/users/([A-Za-z0-9_.-]+)\"",
                    "\"username\"\\s*:\\s*\"([^\"]+)\"",
                    "class=\"username\"[^>]*>([^<]+)<"
                ]
                for p in patterns {
                    if let v = self.firstGroup(p, in: html), !v.isEmpty,
                       v.lowercased() != "login", v.lowercased() != "signup" {
                        name = v; break
                    }
                }
            }
            if !name.isEmpty { self.accountUsername = name }
            DispatchQueue.main.async { completion(name) }
        }.resume()
    }

    private func finish(_ ok: Bool, _ msg: String, _ cb: @escaping (Bool, String) -> Void) {
        DispatchQueue.main.async { cb(ok, msg) }
    }

    // MARK: - Cookies

    func copyCookiesToWebView(completion: (() -> Void)? = nil) {
        let cookies = HTTPCookieStorage.shared.cookies ?? []
        let store = WKWebsiteDataStore.default().httpCookieStore
        guard !cookies.isEmpty else { completion?(); return }
        let group = DispatchGroup()
        for cookie in cookies {
            group.enter()
            store.setCookie(cookie) { group.leave() }
        }
        group.notify(queue: .main) { completion?() }
    }

    /// WKWebView cookies (web login) are not visible to URLSession by default.
    func syncWebViewCookiesToHTTP(completion: (() -> Void)? = nil) {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            for cookie in cookies { HTTPCookieStorage.shared.setCookie(cookie) }
            DispatchQueue.main.async { completion?() }
        }
    }

    func persistSessionCookies(completion: (() -> Void)? = nil) {
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { cookies in
            let sessionCookies = cookies.filter { $0.isSessionOnly }
            guard !sessionCookies.isEmpty else { completion?(); return }

            var converted: [HTTPCookie] = []
            for cookie in sessionCookies {
                guard var props = cookie.properties else { continue }
                props[.expires] = Date().addingTimeInterval(60 * 60 * 24 * 365 * 5)
                if let persistent = HTTPCookie(properties: props) { converted.append(persistent) }
            }
            guard !converted.isEmpty else { completion?(); return }

            let deleteGroup = DispatchGroup()
            for cookie in sessionCookies {
                deleteGroup.enter()
                store.delete(cookie) { deleteGroup.leave() }
            }
            deleteGroup.notify(queue: .main) {
                let setGroup = DispatchGroup()
                for cookie in converted {
                    setGroup.enter()
                    store.setCookie(cookie) { setGroup.leave() }
                }
                setGroup.notify(queue: .main) {
                    converted.forEach { HTTPCookieStorage.shared.setCookie($0) }
                    completion?()
                }
            }
        }
    }

    func hasSessionCookies(completion: @escaping (Bool) -> Void) {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            let host = URL(string: self.loginURL)?.host ?? ""
            let relevant = cookies.contains { cookie in
                let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                return !domain.isEmpty && (host == domain || host.hasSuffix("." + domain))
            }
            DispatchQueue.main.async { completion(relevant) }
        }
    }

    /// Re-validates a web login: any session cookie means the account is connected.
    func refreshLoginStateFromCookies(completion: @escaping (Bool) -> Void) {
        syncWebViewCookiesToHTTP {
            self.hasSessionCookies { hasCookies in
                guard hasCookies else { completion(false); return }
                if !self.isLoggedIn { self.isLoggedIn = true }
                if self.accountUsername.isEmpty {
                    self.resolveUsername { _ in
                        NotificationCenter.default.post(name: .didUpdateAccountSession, object: nil)
                        completion(true)
                    }
                    return
                }
                NotificationCenter.default.post(name: .didUpdateAccountSession, object: nil)
                completion(true)
            }
        }
    }

    func refreshUsername(completion: (() -> Void)? = nil) {
        if !accountUsername.isEmpty { completion?(); return }
        resolveUsername { _ in completion?() }
    }

    func logout(completion: (() -> Void)? = nil) {
        isLoggedIn = false
        accountUsername = ""
        autocompleteToken = nil

        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { cookies in
            let group = DispatchGroup()
            for cookie in cookies {
                group.enter()
                store.delete(cookie) { group.leave() }
            }
            group.notify(queue: .main) {
                if let url = URL(string: self.loginURL),
                   let stored = HTTPCookieStorage.shared.cookies(for: url) {
                    stored.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
                }
                HTTPCookieStorage.shared.cookies?.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
                completion?()
            }
        }
    }
}

extension Notification.Name {
    static let didUpdateAccountSession = Notification.Name("didUpdateAccountSession")
}
