//
//  AccountSession_V34.swift
//  unusable_app
//
//  V34: Rock-solid 100% native authentication & persistent session vault.
//  Fixes:
//    1. Sends `email` + exact `<form class="js-loginFormModal js-loginForm">` hidden fields
//       to the redirected regional host (`fr.pornhub.com` / `www.pornhub.com`), fixing
//       "Invalid entry. Use a valid email address to log in".
//    2. Eliminates `WKWebsiteDataStore` XPC cookie deletion races that randomly wiped `il`
//       session cookies (causing HTTP 404 on History, empty Playlists, and HTTP 400 on Favorites).
//    3. Strips `HTTPCookiePropertyKey.discard`, sets 5-year expiry, mirrors cookies across
//       `.pornhub.com`, `www.pornhub.com`, and `fr.pornhub.com`, and persists them to Keychain.
//    4. Stores credentials encrypted in iOS Keychain (`Security`) for automatic silent
//       re-authentication if the server session ever expires, plus native 2FA support.
//

import Foundation
import Security

extension Notification.Name {
    static let didUpdateAccountSession = Notification.Name("didUpdateAccountSession")
    static let didUpdateAccountFavorites = Notification.Name("didUpdateAccountFavorites")
    static let didUpdateAccountPlaylists = Notification.Name("didUpdateAccountPlaylists")
    static let didUpdateAccountSubscriptions = Notification.Name("didUpdateAccountSubscriptions")
}

final class AccountSession {
    static let shared = AccountSession()

    struct TwoFactorChallenge {
        let email: String
        let token2: String
        let authyId: String
        let authyIdHashed: String
        let xsrfToken: String
        let authURL: URL
        let referer: String
    }

    enum LoginOutcome {
        case success
        case twoFactorRequired(TwoFactorChallenge)
        case failure(String)
    }

    private let loggedInKey = "accountLoggedIn"
    private let usernameKey = "accountUsername"
    private let autocompleteTokenKey = "autocompleteToken"
    private let activeHostKey = "accountActiveHost_V34"
    private let cookieBackupDefaultsKey = "persistedPornhubCookies_V34"

    private let keychainCredsService = "com.anonymous.unusable_app.credentials.v34"
    private let keychainCookiesService = "com.anonymous.unusable_app.cookies.v34"
    private let keychainAccountName = "primary"

    let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"

    private let cookieLock = NSLock()
    private actor ReloginGate {
        private var currentTask: Task<Bool, Never>?

        func run(_ operation: @escaping () async -> Bool) async -> Bool {
            if let existing = currentTask {
                return await existing.value
            }
            let task = Task { await operation() }
            currentTask = task
            let result = await task.value
            currentTask = nil
            return result
        }
    }
    private let reloginGate = ReloginGate()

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

    var activeHost: String {
        get {
            let stored = UserDefaults.standard.string(forKey: activeHostKey) ?? ""
            return stored.isEmpty ? "www.pornhub.com" : stored
        }
        set {
            let cleaned = newValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if cleaned.hasSuffix("pornhub.com") {
                UserDefaults.standard.set(cleaned, forKey: activeHostKey)
            }
        }
    }

    var activeBaseURL: String {
        "https://\(activeHost)"
    }

    func videoURL(for videoID: String) -> String {
        "https://www.pornhub.com/view_video.php?viewkey=\(videoID)"
    }

    private init() {
        HTTPCookieStorage.shared.cookieAcceptPolicy = .always
        restorePersistedCookies()
        ensureAgeCookies()
    }

    // MARK: - Launch bootstrap

    func bootstrapOnLaunch() {
        HTTPCookieStorage.shared.cookieAcceptPolicy = .always
        restorePersistedCookies()
        ensureAgeCookies()
        normalizeAndMirrorHTTPCookies()

        guard isLoggedIn else { return }
        // If user logged in previously and auth cookies got cleared by OS, silently re-auth in background.
        if !hasAuthSessionCookie, hasStoredCredentials {
            Task {
                _ = await silentReloginIfPossible()
            }
        } else if accountUsername.isEmpty || accountUsername.contains("@") {
            resolveUsernameFromAuthenticatedPage { _ in }
        }
    }

    var hasAuthSessionCookie: Bool {
        let cookies = HTTPCookieStorage.shared.cookies ?? []
        return cookies.contains { c in
            guard c.domain.lowercased().contains("pornhub") else { return false }
            let n = c.name.lowercased()
            return (n == "il" || n == "ws" || n == "phpsessid") && !c.value.isEmpty
        }
    }

    var hasStoredCredentials: Bool {
        loadCredentialsFromKeychain() != nil
    }

    // MARK: - Cookie Vault (Zero WKWebView races)

    func ensureFreshCookies() {
        HTTPCookieStorage.shared.cookieAcceptPolicy = .always
        ensureAgeCookies()
        let hasPornhubSession = (HTTPCookieStorage.shared.cookies ?? []).contains {
            $0.domain.lowercased().contains("pornhub") && ($0.name == "il" || $0.name == "sessid" || $0.name == "ss")
        }
        if !hasPornhubSession {
            restorePersistedCookies()
        }
        normalizeAndMirrorHTTPCookies()
    }

    func captureCurrentHTTPCookies() {
        normalizeAndMirrorHTTPCookies()
        persistHTTPCookiesToStorage()
    }

    func ensureAgeCookies() {
        let pairs: [(String, String)] = [
            ("age_verified", "1"),
            ("accessAgeDisclaimerPH", "1"),
            ("accessAgeDisclaimerUK", "1"),
            ("accessPH", "1"),
            ("cookieConsent", "3")
        ]
        let expiry = Date().addingTimeInterval(60 * 60 * 24 * 365 * 3)
        let domains = [".pornhub.com", "www.pornhub.com", "fr.pornhub.com"]
        for domain in domains {
            for (name, value) in pairs {
                let props: [HTTPCookiePropertyKey: Any] = [
                    .domain: domain,
                    .path: "/",
                    .name: name,
                    .value: value,
                    .secure: "TRUE",
                    .expires: expiry
                ]
                if let cookie = HTTPCookie(properties: props) {
                    HTTPCookieStorage.shared.setCookie(cookie)
                }
            }
        }
    }

    private func normalizeAndMirrorHTTPCookies() {
        cookieLock.lock()
        defer { cookieLock.unlock() }

        let storage = HTTPCookieStorage.shared
        let pornhubCookies = (storage.cookies ?? []).filter {
            $0.domain.lowercased().contains("pornhub")
        }
        guard !pornhubCookies.isEmpty else { return }

        let futureExpiry = Date().addingTimeInterval(60 * 60 * 24 * 365 * 5)
        var byName: [String: HTTPCookie] = [:]

        for cookie in pornhubCookies {
            // Convert session-only cookies (`Discard = TRUE`) into persistent cookies
            if var props = cookie.properties {
                let needsPersistence = cookie.isSessionOnly || props[.discard] != nil || props[.expires] == nil
                if needsPersistence {
                    props.removeValue(forKey: .discard)
                    props[.expires] = futureExpiry
                    if let upgraded = HTTPCookie(properties: props) {
                        storage.setCookie(upgraded)
                        byName[cookie.name] = upgraded
                        continue
                    }
                }
            }
            // Prefer cookies from activeHost if multiple exist
            if byName[cookie.name] == nil || cookie.domain.lowercased().contains(activeHost) {
                byName[cookie.name] = cookie
            }
        }

        // Mirror critical cookies across `.pornhub.com`, `www.pornhub.com`, and `fr.pornhub.com`
        let targetDomains = [".pornhub.com", "www.pornhub.com", "fr.pornhub.com"]
        let existingKeys = Set((storage.cookies ?? []).map { "\($0.domain.lowercased())::\($0.name)" })

        for (_, sourceCookie) in byName {
            // Do NOT overwrite host-specific `rp` routing cookies across subdomains if already present
            if sourceCookie.name == "rp" { continue }
            guard let baseProps = sourceCookie.properties else { continue }
            for targetDomain in targetDomains {
                let key = "\(targetDomain)::\(sourceCookie.name)"
                if existingKeys.contains(key) { continue }
                var props = baseProps
                props[.domain] = targetDomain
                props.removeValue(forKey: .discard)
                if props[.expires] == nil {
                    props[.expires] = futureExpiry
                }
                if let mirrored = HTTPCookie(properties: props) {
                    storage.setCookie(mirrored)
                }
            }
        }
    }

    private func persistHTTPCookiesToStorage() {
        cookieLock.lock()
        defer { cookieLock.unlock() }

        let pornhubCookies = (HTTPCookieStorage.shared.cookies ?? []).filter {
            $0.domain.lowercased().contains("pornhub")
        }
        guard !pornhubCookies.isEmpty else { return }

        let futureExpiry = Date().addingTimeInterval(60 * 60 * 24 * 365 * 5)
        var serialized: [[String: Any]] = []
        for cookie in pornhubCookies {
            guard var rawProps = cookie.properties else { continue }
            rawProps.removeValue(forKey: .discard)
            if rawProps[.expires] == nil {
                rawProps[.expires] = futureExpiry
            }
            var stringKeyed: [String: Any] = [:]
            for (k, v) in rawProps {
                if let url = v as? URL {
                    stringKeyed[k.rawValue] = url.absoluteString
                } else if v is String || v is NSNumber || v is Date || v is Data {
                    stringKeyed[k.rawValue] = v
                } else {
                    stringKeyed[k.rawValue] = String(describing: v)
                }
            }
            serialized.append(stringKeyed)
        }

        guard let data = try? PropertyListSerialization.data(fromPropertyList: serialized, format: .binary, options: 0) else {
            return
        }
        saveKeychainData(data, service: keychainCookiesService, account: keychainAccountName)
        UserDefaults.standard.set(data, forKey: cookieBackupDefaultsKey)
    }

    private func restorePersistedCookies() {
        cookieLock.lock()
        defer { cookieLock.unlock() }

        let data = loadKeychainData(service: keychainCookiesService, account: keychainAccountName)
            ?? UserDefaults.standard.data(forKey: cookieBackupDefaultsKey)
        guard let data = data,
              let array = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [[String: Any]] else {
            return
        }

        let futureExpiry = Date().addingTimeInterval(60 * 60 * 24 * 365 * 5)
        for dict in array {
            var props: [HTTPCookiePropertyKey: Any] = [:]
            for (k, v) in dict {
                props[HTTPCookiePropertyKey(rawValue: k)] = v
            }
            props.removeValue(forKey: .discard)
            if props[.expires] == nil {
                props[.expires] = futureExpiry
            }
            if let cookie = HTTPCookie(properties: props) {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
        }
    }

    // MARK: - Login (100% Native)

    func login(identifier: String, password: String, completion: @escaping (Bool, String) -> Void) {
        loginWithOutcome(identifier: identifier, password: password) { outcome in
            switch outcome {
            case .success:
                completion(true, "")
            case .twoFactorRequired:
                completion(false, "Validation à deux facteurs requise.")
            case .failure(let msg):
                completion(false, msg)
            }
        }
    }

    func loginWithOutcome(identifier: String, password: String, completion: @escaping (LoginOutcome) -> Void) {
        let trimmedID = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, !password.isEmpty else {
            DispatchQueue.main.async { completion(.failure("Veuillez saisir votre adresse e-mail et votre mot de passe.")) }
            return
        }

        HTTPCookieStorage.shared.cookieAcceptPolicy = .always
        ensureAgeCookies()

        guard let initialLoginURL = URL(string: "https://www.pornhub.com/login") else {
            DispatchQueue.main.async { completion(.failure("URL de connexion invalide.")) }
            return
        }

        var pageReq = URLRequest(url: initialLoginURL)
        pageReq.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        pageReq.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        pageReq.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        pageReq.cachePolicy = .reloadIgnoringLocalCacheData
        pageReq.timeoutInterval = 30

        URLSession.shared.dataTask(with: pageReq) { [weak self] data, response, error in
            guard let self = self else { return }
            guard error == nil,
                  let data = data,
                  let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                self.finishOutcome(.failure("Impossible de joindre le serveur de connexion."), completion)
                return
            }

            let finalLoginURL = (response as? HTTPURLResponse)?.url ?? initialLoginURL
            let host = finalLoginURL.host ?? "fr.pornhub.com"
            self.activeHost = host
            let origin = "https://\(host)"

            if let auto = self.firstGroup("data-autocomplete=\"token=([^&\"']+)", in: html) {
                self.autocompleteToken = auto
            }

            let formFields = self.extractLoginFormFields(from: html)
            let csrfToken = formFields["token"]
                ?? self.firstGroup("\"loginUrl\"\\s*:\\s*\"\\\\/front\\\\/authenticate\"[^}]*\"token\"\\s*:\\s*\"([^\"]+)\"", in: html)
                ?? self.firstGroup("var\\s+LOGIN_PAGE\\s*=\\s*\\{[\\s\\S]*?\"token\"\\s*:\\s*\"([^\"]+)\"", in: html)
                ?? ""

            guard !csrfToken.isEmpty else {
                self.finishOutcome(.failure("Jeton de sécurité introuvable sur la page de connexion."), completion)
                return
            }

            let redirectToken = formFields["redirect"]
                ?? self.firstGroup("\"redirectFieldValue\"\\s*:\\s*\"([^\"]*)\"", in: html)
                ?? ""

            let payload: [(String, String)] = [
                ("redirect", redirectToken),
                ("user_id", formFields["user_id"] ?? ""),
                ("intended_action", formFields["intended_action"] ?? ""),
                ("token", csrfToken),
                ("from", formFields["from"] ?? "pc_login_modal_:login"),
                ("email", trimmedID),
                ("password", password)
            ]

            guard let authURL = URL(string: "\(origin)/front/authenticate") else {
                self.finishOutcome(.failure("URL d'authentification invalide."), completion)
                return
            }

            var authReq = URLRequest(url: authURL)
            authReq.httpMethod = "POST"
            authReq.cachePolicy = .reloadIgnoringLocalCacheData
            authReq.timeoutInterval = 30
            authReq.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            authReq.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            authReq.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            authReq.setValue(self.userAgent, forHTTPHeaderField: "User-Agent")
            authReq.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
            authReq.setValue(origin, forHTTPHeaderField: "Origin")
            authReq.setValue(finalLoginURL.absoluteString, forHTTPHeaderField: "Referer")
            authReq.httpBody = payload.map { "\(self.formEncode($0.0))=\(self.formEncode($0.1))" }.joined(separator: "&").data(using: .utf8)

            URLSession.shared.dataTask(with: authReq) { authData, _, authErr in
                guard authErr == nil, let authData = authData else {
                    self.finishOutcome(.failure("La requête d'authentification a échoué."), completion)
                    return
                }

                guard let json = (try? JSONSerialization.jsonObject(with: authData)) as? [String: Any] else {
                    self.finishOutcome(.failure("Réponse inattendue du serveur de connexion."), completion)
                    return
                }

                // Check if 2FA verification is required
                let twoStep = Self.boolValue(json["twoStepVerification"])
                if twoStep {
                    let xsrf = self.firstGroup("id=\"xsrfToken\"[^>]*value=\"([^\"]+)\"", in: html) ?? csrfToken
                    let challenge = TwoFactorChallenge(
                        email: (json["email"] as? String) ?? trimmedID,
                        token2: (json["autoLoginParameter"] as? String) ?? "",
                        authyId: Self.stringValue(json["authyId"]),
                        authyIdHashed: (json["authyIdHashed"] as? String) ?? "",
                        xsrfToken: xsrf,
                        authURL: authURL,
                        referer: finalLoginURL.absoluteString
                    )
                    self.finishOutcome(.twoFactorRequired(challenge), completion)
                    return
                }

                let ok = Self.boolValue(json["success"])
                let message = Self.cleanServerMessage((json["message"] as? String) ?? "")
                if !ok {
                    let fallback = message.isEmpty
                        ? (trimmedID.contains("@") ? "Identifiants invalides." : "Utilisez l'adresse e-mail de votre compte (et non le pseudo) pour vous connecter.")
                        : message
                    self.finishOutcome(.failure(fallback), completion)
                    return
                }

                self.completeAuthenticatedSession(
                    json: json,
                    origin: origin,
                    identifier: trimmedID,
                    password: password,
                    completion: completion
                )
            }.resume()
        }.resume()
    }

    func verifyTwoFactor(code: String,
                         challenge: TwoFactorChallenge,
                         identifier: String,
                         password: String,
                         completion: @escaping (LoginOutcome) -> Void) {
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCode.isEmpty else {
            finishOutcome(.failure("Veuillez saisir le code reçu."), completion)
            return
        }

        let origin: String = {
            if let h = challenge.authURL.host { return "https://\(h)" }
            return activeBaseURL
        }()

        let payload: [(String, String)] = [
            ("email", challenge.email),
            ("token2", challenge.token2),
            ("verification_modal", "1"),
            ("authyId", challenge.authyId),
            ("authyIdHashed", challenge.authyIdHashed),
            ("token", challenge.xsrfToken),
            ("verification_code", trimmedCode)
        ]

        var req = URLRequest(url: challenge.authURL)
        req.httpMethod = "POST"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 30
        req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(origin, forHTTPHeaderField: "Origin")
        req.setValue(challenge.referer, forHTTPHeaderField: "Referer")
        req.httpBody = payload.map { "\(formEncode($0.0))=\(formEncode($0.1))" }.joined(separator: "&").data(using: .utf8)

        URLSession.shared.dataTask(with: req) { [weak self] data, _, err in
            guard let self = self else { return }
            guard err == nil,
                  let data = data,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                self.finishOutcome(.failure("Échec de la vérification du code."), completion)
                return
            }
            guard Self.boolValue(json["success"]) else {
                let msg = Self.cleanServerMessage((json["message"] as? String) ?? "Code invalide.")
                self.finishOutcome(.failure(msg.isEmpty ? "Code invalide." : msg), completion)
                return
            }
            self.completeAuthenticatedSession(
                json: json,
                origin: origin,
                identifier: identifier,
                password: password,
                completion: completion
            )
        }.resume()
    }

    private func completeAuthenticatedSession(json: [String: Any],
                                              origin: String,
                                              identifier: String,
                                              password: String,
                                              completion: @escaping (LoginOutcome) -> Void) {
        saveCredentialsToKeychain(identifier: identifier, password: password)
        isLoggedIn = true

        if let directName = json["username"] as? String, !directName.isEmpty, !directName.contains("@") {
            accountUsername = directName
        }

        // Follow `json["redirect"]` if provided so Pornhub finalizes all session cookies (`il`, `ss`, `sessid`).
        let redirectString = (json["redirect"] as? String) ?? ""
        let followURL: URL? = {
            if redirectString.hasPrefix("http") { return URL(string: redirectString) }
            if redirectString.hasPrefix("/") { return URL(string: origin + redirectString) }
            return URL(string: origin + "/")
        }()

        let finalize: (String?) -> Void = { [weak self] pageHTML in
            guard let self = self else { return }
            if let html = pageHTML, let extracted = self.extractAuthenticatedUsername(from: html), !extracted.isEmpty {
                self.accountUsername = extracted
            }
            self.captureCurrentHTTPCookies()

            if self.accountUsername.isEmpty || self.accountUsername.contains("@") {
                self.resolveUsernameFromAuthenticatedPage { _ in
                    self.captureCurrentHTTPCookies()
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .didUpdateAccountSession, object: nil)
                        completion(.success)
                    }
                }
            } else {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .didUpdateAccountSession, object: nil)
                    completion(.success)
                }
            }
        }

        guard let url = followURL else {
            finalize(nil)
            return
        }

        var followReq = URLRequest(url: url)
        followReq.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        followReq.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        followReq.setValue(origin + "/login", forHTTPHeaderField: "Referer")
        followReq.cachePolicy = .reloadIgnoringLocalCacheData
        followReq.timeoutInterval = 25

        URLSession.shared.dataTask(with: followReq) { [weak self] data, resp, _ in
            if let finalHost = (resp as? HTTPURLResponse)?.url?.host, finalHost.hasSuffix("pornhub.com") {
                self?.activeHost = finalHost
            }
            let html = data.flatMap { String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .isoLatin1) }
            finalize(html)
        }.resume()
    }

    // MARK: - Silent Auto-Relogin (prevents mid-session 404/400/empty playlists)

    func silentReloginIfPossible() async -> Bool {
        await reloginGate.run { [weak self] in
            guard let self = self,
                  let creds = self.loadCredentialsFromKeychain() else {
                return false
            }
            return await withCheckedContinuation { cont in
                self.loginWithOutcome(identifier: creds.identifier, password: creds.password) { outcome in
                    if case .success = outcome {
                        cont.resume(returning: true)
                    } else {
                        cont.resume(returning: false)
                    }
                }
            }
        }
    }

    // MARK: - Strict Authenticated Username Resolution

    func resolveUsernameFromAuthenticatedPage(completion: @escaping (String) -> Void) {
        ensureFreshCookies()
        guard let url = URL(string: activeBaseURL + "/") else {
            DispatchQueue.main.async { completion(self.accountUsername) }
            return
        }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 20

        URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
            guard let self = self else { return }
            if let host = (resp as? HTTPURLResponse)?.url?.host, host.hasSuffix("pornhub.com") {
                self.activeHost = host
            }
            var resolved = self.accountUsername
            if let data = data,
               let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
               let found = self.extractAuthenticatedUsername(from: html),
               !found.isEmpty {
                resolved = found
                self.accountUsername = found
            }
            self.captureCurrentHTTPCookies()
            DispatchQueue.main.async { completion(resolved) }
        }.resume()
    }

    /// Extracts ONLY the logged-in user's own username (never random video uploader links).
    func extractAuthenticatedUsername(from html: String) -> String? {
        let strictPatterns = [
            "id=\"headerProfileMenu\"[\\s\\S]{0,800}?href=\"/users/([A-Za-z0-9_.-]+)\"",
            "class=\"[^\"]*userMenu[^\"]*\"[\\s\\S]{0,1200}?href=\"/users/([A-Za-z0-9_.-]+)\"",
            "id=\"profileMenuDropdown\"[\\s\\S]{0,1200}?href=\"/users/([A-Za-z0-9_.-]+)\"",
            "data-username=\"([A-Za-z0-9_.-]+)\"",
            "\"profileUrl\"\\s*:\\s*\"\\\\?/users\\\\?/([A-Za-z0-9_.-]+)\"",
            "\"userProfileUrl\"\\s*:\\s*\"\\\\?/users\\\\?/([A-Za-z0-9_.-]+)\"",
            "href=\"/users/([A-Za-z0-9_.-]+)/videos/recent\"",
            "href=\"/users/([A-Za-z0-9_.-]+)/playlists\""
        ]
        let reserved: Set<String> = ["login", "signup", "discover", "search", "logout", "create_account_select", "model_signup"]
        for pattern in strictPatterns {
            if let candidate = firstGroup(pattern, in: html),
               !candidate.isEmpty,
               !candidate.contains("@"),
               !reserved.contains(candidate.lowercased()) {
                return candidate
            }
        }
        return nil
    }

    // MARK: - Logout

    func logout(completion: (() -> Void)? = nil) {
        isLoggedIn = false
        accountUsername = ""
        autocompleteToken = nil

        deleteKeychainItem(service: keychainCredsService, account: keychainAccountName)
        deleteKeychainItem(service: keychainCookiesService, account: keychainAccountName)
        UserDefaults.standard.removeObject(forKey: cookieBackupDefaultsKey)

        HTTPCookieStorage.shared.cookies?.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
        ensureAgeCookies()

        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .didUpdateAccountSession, object: nil)
            completion?()
        }
    }

    // MARK: - Form Parsing Helpers

    private func extractLoginFormFields(from html: String) -> [String: String] {
        // Isolate `<form ... js-loginForm ...>...</form>` so hidden fields from 2FA/search forms never collide.
        let scope = firstGroup("<form[^>]*class=\"[^\"]*js-loginForm[^\"]*\"[^>]*>([\\s\\S]*?)</form>", in: html) ?? html
        var fields: [String: String] = [:]
        guard let regex = try? NSRegularExpression(pattern: "<input\\b[^>]*>", options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return fields
        }
        let ns = scope as NSString
        for match in regex.matches(in: scope, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: match.range)
            let inputType = (attribute("type", in: tag) ?? "text").lowercased()
            guard inputType == "hidden",
                  let name = attribute("name", in: tag) else { continue }
            let value = attribute("value", in: tag) ?? ""
            if fields[name] == nil {
                fields[name] = value
            }
        }
        return fields
    }

    private func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: name) + "\\s*=\\s*\"([^\"]*)\""
        return firstGroup(pattern, in: tag)
    }

    private func firstGroup(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1,
              m.range(at: 1).location != NSNotFound else {
            return nil
        }
        return ns.substring(with: m.range(at: 1))
    }

    private func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private static func boolValue(_ any: Any?) -> Bool {
        if let b = any as? Bool { return b }
        if let i = any as? Int { return i != 0 }
        if let s = any as? String {
            let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return lower == "1" || lower == "true" || lower == "pass" || lower == "ok"
        }
        return false
    }

    private static func stringValue(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let i = any as? Int { return String(i) }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    private static func cleanServerMessage(_ raw: String) -> String {
        raw.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func finishOutcome(_ outcome: LoginOutcome, _ completion: @escaping (LoginOutcome) -> Void) {
        DispatchQueue.main.async { completion(outcome) }
    }

    // MARK: - Keychain Helpers (Encrypted OS Storage)

    private func saveCredentialsToKeychain(identifier: String, password: String) {
        let dict: [String: String] = ["id": identifier, "pw": password]
        guard let data = try? JSONEncoder().encode(dict) else { return }
        saveKeychainData(data, service: keychainCredsService, account: keychainAccountName)
    }

    private func loadCredentialsFromKeychain() -> (identifier: String, password: String)? {
        guard let data = loadKeychainData(service: keychainCredsService, account: keychainAccountName),
              let dict = try? JSONDecoder().decode([String: String].self, from: data),
              let id = dict["id"], !id.isEmpty,
              let pw = dict["pw"], !pw.isEmpty else {
            return nil
        }
        return (id, pw)
    }

    private func saveKeychainData(_ data: Data, service: String, account: String) {
        deleteKeychainItem(service: service, account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private func loadKeychainData(service: String, account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess else { return nil }
        return item as? Data
    }

    private func deleteKeychainItem(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
