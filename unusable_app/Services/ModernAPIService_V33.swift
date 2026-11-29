//
//  ModernAPIService_V33.swift
//  unusable_app
//
//  V33: Native async service - zero external dependencies, zero site screens.
//  Fixes:
//    - playlistVideos now syncs cookies across all pornhub subdomains (`www.`, `fr.`, `.pornhub.com`),
//      cleans malformed `href="..."` cached URLs, supports non-numeric playlist slugs (`watchlater`),
//      and tries `www.`, `fr.`, and watch-page playlist sidebar fallbacks instead of HTTP 404.
//    - accountPlaylists queries user's overview + private + public playlist pages (never global `/playlists`).
//    - resolveStream follows regional redirects (`fr.pornhub.com`), resolves relative/absolute `get_media`,
//      sets age-disclaimer cookies, and returns ordered MP4 + HLS candidates for resilient playback.
//

import Foundation
import WebKit

enum ModernAPIError: Error, LocalizedError {
    case invalidURL, noData, httpStatus(Int), decoding(Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "URL invalide"
        case .noData: return "Aucune donnée reçue"
        case .httpStatus(let c): return "Erreur HTTP \(c)"
        case .decoding(let e): return "Décodage : \(e.localizedDescription)"
        }
    }
}

final class ModernAPIService {
    static let shared = ModernAPIService()

    private let base = "https://www.pornhub.com"
    private let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"

    private var femaleStarsCache: [ProfileResult]?
    private var maleStarNames: Set<String> = []
    private var categoriesCache: [(id: Int, name: String)]?

    private init() {
        ensureAgeCookies()
    }

    // MARK: - Networking

    private func ensureAgeCookies() {
        HTTPCookieStorage.shared.cookieAcceptPolicy = .always
        let pairs: [(String, String)] = [
            ("age_verified", "1"),
            ("accessAgeDisclaimerPH", "1"),
            ("accessAgeDisclaimerUK", "1"),
            ("accessPH", "1")
        ]
        let expiry = Date().addingTimeInterval(60 * 60 * 24 * 365 * 2)
        for (name, value) in pairs {
            let props: [HTTPCookiePropertyKey: Any] = [
                .domain: ".pornhub.com",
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

    private func request(path: String, query: [String: String] = [:]) -> URLRequest? {
        var comps = URLComponents(string: base + path)
        if !query.isEmpty {
            comps?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/html;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.timeoutInterval = 45
        return req
    }

    private func request(absoluteURL string: String) -> URLRequest? {
        guard let url = URL(string: string) else { return nil }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/html;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.timeoutInterval = 45
        return req
    }

    private func dataWithResponse(with req: URLRequest) async throws -> (Data, HTTPURLResponse?) {
        try await withCheckedThrowingContinuation { cont in
            URLSession.shared.dataTask(with: req) { data, resp, err in
                if let err = err { cont.resume(throwing: err); return }
                guard let data = data else { cont.resume(throwing: ModernAPIError.noData); return }
                let http = resp as? HTTPURLResponse
                if let http = http, http.statusCode >= 400 {
                    cont.resume(throwing: ModernAPIError.httpStatus(http.statusCode)); return
                }
                cont.resume(returning: (data, http))
            }.resume()
        }
    }

    private func data(with req: URLRequest) async throws -> Data {
        try await dataWithResponse(with: req).0
    }

    // MARK: - Straight-only guard

    private func isBanned(_ text: String?) -> Bool {
        guard let text = text?.lowercased(), !text.isEmpty else { return false }
        let words = ["gay", "trans", "shemale", "sissy", "bisexual", "twink"]
        return words.contains { text.contains($0) }
    }

    private func isStraight(_ video: Video) -> Bool {
        guard (video.segment ?? "").lowercased() == "straight" else { return false }
        if let cats = video.categories, cats.contains(where: { isBanned($0.category) }) { return false }
        if let tags = video.tags, tags.contains(where: { isBanned($0.tag_name) }) { return false }
        return true
    }

    private func isFemaleProfileName(_ name: String) -> Bool {
        !maleStarNames.contains(name.lowercased()) && !isBanned(name)
    }

    // MARK: - Video Search

    func searchVideos(query: String, filters: SearchFilters, page: Int) async throws -> [Video] {
        var params = ["page": "\(page)", "orientation": "straight"]
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty { params["search"] = term }
        if let cat = filters.category, !cat.isEmpty { params["category"] = cat }
        switch filters.sort {
        case .views: params["ordering"] = "mostviewed"
        case .rating: params["ordering"] = "rating"
        case .newest: params["ordering"] = "newest"
        case .longest: params["ordering"] = "mostviewed"
        case .relevant: break
        }
        guard let req = request(path: "/webmasters/search", query: params) else { throw ModernAPIError.invalidURL }
        let jsonVideos: [Video]
        do {
            let payload = try await self.data(with: req)
            let decoded = try JSONDecoder().decode(VideosResponseModel.self, from: payload).videos
            if decoded.isEmpty, !term.isEmpty {
                jsonVideos = try await searchVideosHTML(term: term, page: page, filters: filters)
            } else {
                jsonVideos = decoded
            }
        } catch {
            let fallback = try? await searchVideosHTML(term: term, page: page, filters: filters)
            guard let found = fallback else { throw error }
            jsonVideos = found
        }
        var videos = jsonVideos.filter { v in
            guard isStraight(v) else { return false }
            if filters.minimumRating > 0, (v.rating ?? 0) < Double(filters.minimumRating) { return false }
            if filters.minimumDurationMinutes > 0, durationMinutes(v.duration) < filters.minimumDurationMinutes { return false }
            if filters.onlyHD {
                let hasHD = v.thumbs?.contains { (Int($0.width ?? "") ?? 0) >= 640 } ?? false
                if !hasHD { return false }
            }
            return true
        }
        if filters.sort == .longest { videos.sort { durationMinutes($0.duration) > durationMinutes($1.duration) } }
        return videos
    }

    private func searchVideosHTML(term: String, page: Int, filters: SearchFilters) async throws -> [Video] {
        ensureAgeCookies()
        var params = ["search": term, "page": "\(page)"]
        if let category = filters.category, !category.isEmpty { params["category"] = category }
        guard let req = request(path: "/video/search", query: params) else { throw ModernAPIError.invalidURL }
        var pageRequest = req
        pageRequest.setValue("https://www.pornhub.com/", forHTTPHeaderField: "Referer")
        let payload = try await data(with: pageRequest)
        let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) ?? ""
        let found = HtmlParserService.shared.parseSearchVideosHTML(html)
        guard !found.isEmpty else { throw ModernAPIError.noData }
        return found
    }

    func profileVideos(name: String, page: Int) async throws -> [Video] {
        try await searchVideos(query: name, filters: SearchFilters(minimumRating: 0), page: page)
    }

    private func durationMinutes(_ t: String?) -> Int {
        guard let t = t else { return 0 }
        let p = t.split(separator: ":").compactMap { Int($0) }
        return p.count >= 2 ? p[0] * 60 + p[1] : (p.count == 1 ? p[0] : 0)
    }

    func videoDetail(id: String) async throws -> Video? {
        guard let req = request(path: "/webmasters/video_by_id", query: ["id": id]) else { throw ModernAPIError.invalidURL }
        let data = try await data(with: req)
        return try JSONDecoder().decode(VideoResult.self, from: data).video
    }

    // MARK: - V33: Stream resolution (multi-candidate MP4 + HLS, redirect-aware)

    struct StreamCandidate {
        let url: URL
        let source: String
        let detail: String
        let referer: String
    }

    struct StreamResolution {
        let candidates: [StreamCandidate]
        let source: String
        let detail: String

        var url: URL? { candidates.first?.url }
    }

    func videoStreamURL(id: String) async -> URL? {
        await resolveStream(id: id).url
    }

    func resolveStream(id: String) async -> StreamResolution {
        ensureAgeCookies()
        await syncCookies()

        let page = await videoPage(id: id)
        guard let html = page.html else {
            return StreamResolution(candidates: [], source: "none", detail: "Page vidéo : \(page.detail).")
        }

        let pageReferer = page.finalURL?.absoluteString ?? "\(base)/view_video.php?viewkey=\(id)"
        let definitions = Self.mediaDefinitions(in: html)
        var candidates: [StreamCandidate] = []
        var problems: [String] = []

        // 1. Preferred: direct MP4 streams resolved via /video/get_media
        let mp4Endpoints = definitions
            .filter { (($0["format"] as? String) ?? "").lowercased() == "mp4" }
            .compactMap { $0["videoUrl"] as? String }
            .filter { !$0.isEmpty }

        if let rawEndpoint = mp4Endpoints.first {
            let resolvedEndpointURL: URL? = {
                if rawEndpoint.hasPrefix("http") {
                    return URL(string: rawEndpoint)
                }
                if let basePageURL = page.finalURL ?? URL(string: base) {
                    return URL(string: rawEndpoint, relativeTo: basePageURL)?.absoluteURL
                }
                return URL(string: base + (rawEndpoint.hasPrefix("/") ? rawEndpoint : "/" + rawEndpoint))
            }()

            if let epURL = resolvedEndpointURL, var req = request(absoluteURL: epURL.absoluteString) {
                req.setValue(pageReferer, forHTTPHeaderField: "Referer")
                req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
                do {
                    let payload = try await data(with: req)
                    if let items = try? JSONSerialization.jsonObject(with: payload) as? [[String: Any]] {
                        let parsed = items.compactMap { item -> (Int, URL)? in
                            guard let s = item["videoUrl"] as? String, !s.isEmpty,
                                  let u = URL(string: s) else { return nil }
                            let h = Self.parseHeight(from: item)
                            return (h, u)
                        }
                        // Order: 720p -> 480p -> 240p -> 1080p (avoid 800 MB 1080p unless only option)
                        let ordered = parsed.sorted { a, b in
                            let wa = (a.0 <= 720 && a.0 > 0) ? 1 : 0
                            let wb = (b.0 <= 720 && b.0 > 0) ? 1 : 0
                            if wa != wb { return wa > wb }
                            return a.0 > b.0
                        }
                        for entry in ordered {
                            candidates.append(StreamCandidate(
                                url: entry.1,
                                source: "mp4",
                                detail: "MP4 \(entry.0)p",
                                referer: pageReferer
                            ))
                        }
                        if candidates.isEmpty {
                            problems.append("get_media: liste vide")
                        }
                    } else {
                        problems.append("get_media: JSON invalide")
                    }
                } catch {
                    problems.append("get_media: \(Self.shortError(error))")
                }
            } else {
                problems.append("get_media: URL invalide")
            }
        } else {
            problems.append("get_media: endpoint absent")
        }

        // 2. Fallback: HLS master playlists
        let hlsItems = definitions
            .filter { (($0["format"] as? String) ?? "").lowercased() == "hls" }
            .compactMap { item -> (Int, URL)? in
                guard let string = item["videoUrl"] as? String, !string.isEmpty,
                      let url = URL(string: string) else { return nil }
                return (Self.parseHeight(from: item), url)
            }
            .sorted { a, b in
                let wa = (a.0 <= 720 && a.0 > 0) ? 1 : 0
                let wb = (b.0 <= 720 && b.0 > 0) ? 1 : 0
                if wa != wb { return wa > wb }
                return a.0 > b.0
            }

        for entry in hlsItems {
            candidates.append(StreamCandidate(
                url: entry.1,
                source: "hls",
                detail: "HLS \(entry.0)p",
                referer: pageReferer
            ))
        }

        if let first = candidates.first {
            return StreamResolution(candidates: candidates, source: first.source, detail: first.detail)
        }
        problems.append("HLS: aucun flux")
        return StreamResolution(candidates: [], source: "none", detail: problems.joined(separator: " · "))
    }

    private static func parseHeight(from item: [String: Any]) -> Int {
        if let h = item["height"] as? Int { return h }
        if let hs = item["height"] as? String, let h = Int(hs) { return h }
        if let q = item["quality"] as? Int { return q }
        if let qs = item["quality"] as? String, let q = Int(qs) { return q }
        return 0
    }

    private func videoPage(id: String) async -> (html: String?, finalURL: URL?, detail: String) {
        guard var req = request(path: "/view_video.php", query: ["viewkey": id]) else {
            return (nil, nil, "URL invalide")
        }
        req.setValue("https://www.pornhub.com/", forHTTPHeaderField: "Referer")
        do {
            let (payload, http) = try await dataWithResponse(with: req)
            let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1)
            return (html, http?.url, "HTTP 200")
        } catch {
            return (nil, nil, Self.shortError(error))
        }
    }

    private static func mediaDefinitions(in html: String) -> [[String: Any]] {
        guard let arrayText = Self.jsonArray(after: "\"mediaDefinitions\":", in: html),
              let arrayData = arrayText.data(using: .utf8),
              let items = try? JSONSerialization.jsonObject(with: arrayData) as? [[String: Any]] else { return [] }
        return items
    }

    private static func shortError(_ error: Error) -> String {
        if let api = error as? ModernAPIError { return api.errorDescription ?? api.localizedDescription }
        return (error as NSError).localizedDescription
    }

    private static func jsonArray(after marker: String, in text: String) -> String? {
        guard let range = text.range(of: marker) else { return nil }
        var depth = 0
        var started = false
        var out = ""
        var inString = false
        var escaped = false
        for ch in text[range.upperBound...] {
            if inString {
                out.append(ch)
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
                continue
            }
            if ch == "\"" { inString = true; out.append(ch); continue }
            if ch == "[" { depth += 1; started = true; out.append(ch); continue }
            if ch == "]" {
                depth -= 1
                out.append(ch)
                if started && depth == 0 { break }
                continue
            }
            if started { out.append(ch) }
        }
        return started ? out : nil
    }

    // MARK: - Profiles

    func searchProfiles(query: String, kind: ProfileKind, page: Int) async throws -> [ProfileResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        switch kind {
        case .pornstars:
            if maleStarNames.isEmpty { _ = try? await loadStars() }
            guard let req = request(path: "/pornstars/search", query: ["search": q, "page": "\(page)"]) else { throw ModernAPIError.invalidURL }
            let html = String(data: try await data(with: req), encoding: .utf8) ?? ""
            return HtmlParserService.shared.parsePornstars(html).filter { isFemaleProfileName($0.name) }

        case .channels:
            guard let req = request(path: "/channels/search", query: ["channelSearch": q, "page": "\(page)"]) else { throw ModernAPIError.invalidURL }
            let html = String(data: try await data(with: req), encoding: .utf8) ?? ""
            return HtmlParserService.shared.parseChannels(html).filter {
                !isBanned($0.name) && !isBanned($0.path)
            }

        case .models:
            let suggestions = try await searchSuggestions(query: q)
            var results: [ProfileResult] = []
            var seen = Set<String>()
            for item in suggestions.models {
                guard isFemaleProfileName(item.name), seen.insert(item.slug).inserted else { continue }
                results.append(ProfileResult(id: "model:" + item.slug,
                                             name: item.name,
                                             kind: .models,
                                             avatarURL: nil,
                                             videoCountText: nil,
                                             viewsText: nil,
                                             path: "https://www.pornhub.com/model/\(item.slug)"))
            }
            if results.isEmpty {
                let stars = try await loadStars()
                results = Array(stars.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(40))
            }
            return results
        }
    }

    func searchAllProfiles(query: String, page: Int) async -> [ProfileResult] {
        await withTaskGroup(of: [ProfileResult].self) { group in
            for k in [ProfileKind.pornstars, .models, .channels] {
                group.addTask { (try? await self.searchProfiles(query: query, kind: k, page: page)) ?? [] }
            }
            var merged: [ProfileResult] = []
            var seen = Set<String>()
            for await r in group {
                for p in r {
                    let key = p.name.lowercased()
                    guard seen.insert(key).inserted else { continue }
                    merged.append(p)
                }
            }
            return merged.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    func loadStars() async throws -> [ProfileResult] {
        if let c = femaleStarsCache { return c }
        guard let req = request(path: "/webmasters/stars_detailed") else { throw ModernAPIError.invalidURL }
        let data = try await data(with: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let stars = json["stars"] as? [[String: Any]] else { throw ModernAPIError.noData }
        var res: [ProfileResult] = []
        var males = Set<String>()
        for item in stars {
            guard let s = item["star"] as? [String: Any],
                  let rawName = s["star_name"] as? String else { continue }
            let name = rawName.trimmingCharacters(in: CharacterSet(charactersIn: ", ").union(.whitespacesAndNewlines))
            guard !name.isEmpty else { continue }
            let gender = (s["gender"] as? String)?.lowercased()
            if gender == "male" {
                males.insert(name.lowercased())
                continue
            }
            if isBanned(name) { continue }
            let path = (s["star_url"] as? String) ?? ""
            let thumb = s["star_thumb"] as? String
            let count = s["videos_count_all"] as? String
            res.append(ProfileResult(id: path.isEmpty ? name : path,
                                     name: name,
                                     kind: .models,
                                     avatarURL: thumb,
                                     videoCountText: count,
                                     viewsText: nil,
                                     path: path.isEmpty ? "https://www.pornhub.com/models" : path))
        }
        maleStarNames = males
        femaleStarsCache = res
        return res
    }

    // MARK: - Autocomplete

    func searchSuggestions(query: String) async throws -> SearchSuggestions {
        let t = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return SearchSuggestions() }
        guard let token = await autocompleteToken(),
              let req = request(path: "/api/v1/video/search_autocomplete",
                                query: ["q": t, "alt": "0", "pornstars": "true", "token": token, "orientation": "straight"]) else {
            return await localSuggestions(for: t)
        }
        do {
            let data = try await data(with: req)
            var s = try JSONDecoder().decode(SearchSuggestions.self, from: data)
            s.pornstars = s.pornstars.filter { isFemaleProfileName($0.name) && !isBanned($0.slug) }
            s.models = s.models.filter { isFemaleProfileName($0.name) && !isBanned($0.slug) }
            s.channels = s.channels.filter { !isBanned($0.name) && !isBanned($0.slug) }
            s.queries = s.queries.filter { !isBanned($0) }
            return s
        } catch {
            return await localSuggestions(for: t)
        }
    }

    private func autocompleteToken() async -> String? {
        if let token = AccountSession.shared.autocompleteToken, !token.isEmpty { return token }
        guard let req = request(path: "/") else { return nil }
        guard let data = try? await data(with: req),
              let html = String(data: data, encoding: .utf8),
              let range = html.range(of: "data-autocomplete=\"token=") else { return nil }
        let rest = html[range.upperBound...]
        let end = rest.firstIndex(of: "&") ?? rest.firstIndex(of: "\"")
        guard let end = end else { return nil }
        let token = String(rest[..<end])
        guard !token.isEmpty else { return nil }
        AccountSession.shared.autocompleteToken = token
        return token
    }

    private func localSuggestions(for q: String) async -> SearchSuggestions {
        var s = SearchSuggestions()
        if let stars = try? await loadStars() {
            s.pornstars = Array(stars.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(10).map {
                SearchSuggestionProfile(slug: $0.path, name: $0.name, rank: nil, id: nil)
            })
        }
        if let cats = try? await categories() {
            s.categorySuggestion = cats.filter { $0.name.localizedCaseInsensitiveContains(q) }.map { $0.name }
        }
        return s
    }

    func categories() async throws -> [(id: Int, name: String)] {
        if let c = categoriesCache { return c }
        guard let req = request(path: "/webmasters/categories") else { throw ModernAPIError.invalidURL }
        let data = try await data(with: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["categories"] as? [[String: Any]] else { throw ModernAPIError.noData }
        let res = items.compactMap { it -> (Int, String)? in
            guard let n = it["category"] as? String else { return nil }
            if isBanned(n) { return nil }
            return (it["id"] as? Int ?? 0, n)
        }
        categoriesCache = res
        return res
    }

    // MARK: - Home sections

    func trendingSections() async throws -> [TrendingSection] {
        var secs: [TrendingSection] = []

        async let fresh = searchVideos(query: "", filters: SearchFilters(sort: .newest, minimumRating: 0), page: 1)
        async let most = searchVideos(query: "", filters: SearchFilters(sort: .views, minimumRating: 0), page: 1)
        async let featured = searchVideos(query: "", filters: SearchFilters(minimumRating: 0), page: 1)
        async let amateur = searchVideos(query: "", filters: SearchFilters(category: "amateur", minimumRating: 0), page: 1)
        async let top = searchVideos(query: "", filters: SearchFilters(sort: .rating, minimumRating: 80), page: 1)

        if let v = try? await fresh, !v.isEmpty {
            secs.append(TrendingSection(title: "Nouveautés du jour", videos: Array(v.prefix(20)), kind: .recentlyFeatured))
        }
        if let v = try? await most, !v.isEmpty {
            secs.append(TrendingSection(title: "Les plus vus", videos: Array(v.prefix(20)), kind: .mostViewed))
        }
        if let v = try? await featured, !v.isEmpty {
            secs.append(TrendingSection(title: "À la une", videos: Array(v.prefix(20)), kind: .hot))
        }
        if let v = try? await amateur, !v.isEmpty {
            secs.append(TrendingSection(title: "Top amateurs", videos: Array(v.prefix(20)), kind: .topAmateurs))
        }
        if let v = try? await top, !v.isEmpty {
            secs.append(TrendingSection(title: "Les mieux notées", videos: Array(v.prefix(20)), kind: .topChannels))
        }
        return secs
    }

    // MARK: - Account

    func ensureUsername() async -> String {
        await syncCookies()
        return await resolvedUsername()
    }

    private func accountHTML(path: String) async throws -> String {
        ensureAgeCookies()
        await syncCookies()
        var resolved = path
        if path.contains("{username}") {
            let name = await resolvedUsername()
            guard !name.isEmpty else { throw ModernAPIError.noData }
            resolved = path.replacingOccurrences(of: "{username}", with: name)
        }
        let normalized = resolved.hasPrefix("/") ? resolved : "/" + resolved
        guard var req = request(path: normalized) else { throw ModernAPIError.invalidURL }
        req.setValue(base + "/", forHTTPHeaderField: "Referer")
        let data = try await data(with: req)
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    private func resolvedUsername() async -> String {
        let stored = AccountSession.shared.accountUsername
        if !stored.isEmpty, !stored.contains("@") { return stored }
        guard let req = request(path: "/"),
              let payload = try? await data(with: req),
              let html = String(data: payload, encoding: .utf8) else { return stored }
        let patterns = [
            "data-username=\"([^\"]+)\"",
            "href=\"/users/([A-Za-z0-9_.-]+)\"",
            "\"username\"\\s*:\\s*\"([^\"]+)\""
        ]
        for pattern in patterns {
            if let name = firstCapture(pattern: pattern, in: html),
               !name.isEmpty,
               !["login", "signup", "discover", "search"].contains(name.lowercased()) {
                if name != stored { AccountSession.shared.accountUsername = name }
                return name
            }
        }
        return stored
    }

    func accountVideos(section: AccountSection, username: String, page: Int) async throws -> [Video] {
        let effectiveUser = username.isEmpty ? "{username}" : username
        let basePath = section.path(username: effectiveUser, page: page)
        let paths: [String]
        switch section {
        case .favorites:
            paths = [basePath,
                     "users/{username}/videos/favourites?page=\(page)",
                     "users/{username}/favourites?page=\(page)",
                     "users/{username}/videos/favorites",
                     "favourites?page=\(page)"]
        case .history:
            paths = [basePath,
                     "users/{username}/videos/recent?page=\(page)",
                     "users/{username}/history?page=\(page)"]
        default:
            paths = [basePath]
        }
        var lastError: Error?
        var gotValidHTML = false
        for path in paths {
            do {
                let html = try await accountHTML(path: path)
                gotValidHTML = true
                let found = HtmlParserService.shared.parseVideos(html).filter { isStraight($0) }
                if !found.isEmpty { return found }
                let alternate = HtmlParserService.shared.parseSearchVideosHTML(html).filter { isStraight($0) }
                if !alternate.isEmpty { return alternate }
            } catch { lastError = error }
        }
        if !gotValidHTML, let lastError = lastError { throw lastError }
        return []
    }

    func accountPlaylists(username: String, page: Int) async throws -> [AccountPlaylist] {
        // V33: query the user's own playlists (overview + private + public), never `/playlists` (public global feed).
        let paths = [
            "users/{username}/playlists?page=\(page)",
            "users/{username}/playlists/private?page=\(page)",
            "users/{username}/playlists/public?page=\(page)"
        ]
        var merged: [AccountPlaylist] = []
        var seen = Set<String>()
        var lastError: Error?
        var gotAnyPage = false

        for path in paths {
            do {
                let html = try await accountHTML(path: path)
                gotAnyPage = true
                let found = HtmlParserService.shared.parsePlaylists(html)
                for p in found where seen.insert(p.id).inserted {
                    merged.append(p)
                }
            } catch {
                lastError = error
            }
        }
        if !merged.isEmpty { return merged }
        if !gotAnyPage, let lastError = lastError { throw lastError }
        return []
    }

    func accountSubscriptions(username: String, page: Int) async throws -> [ProfileResult] {
        var lastError: Error?
        var gotAnyPage = false
        for path in ["users/{username}/subscriptions?page=\(page)", "subscriptions",
                     "users/{username}/subscribers?page=\(page)"] {
            do {
                let html = try await accountHTML(path: path)
                gotAnyPage = true
                let found = HtmlParserService.shared.parseSubscriptions(html).filter { !isBanned($0.name) }
                if !found.isEmpty { return found }
            } catch { lastError = error }
        }
        if !gotAnyPage, let lastError = lastError { throw lastError }
        return []
    }

    // MARK: - V33: Playlist videos (cookie-synced, sanitized URL, private & WatchLater resilient)

    func isVideoAllowed(_ video: Video) -> Bool {
        isStraight(video)
    }

    private func firstCapture(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private func csrfToken(from html: String) -> String? {
        firstCapture(pattern: "name=\"token\"\\s+value=\"([^\"]+)\"", in: html)
            ?? firstCapture(pattern: "var token\\s*=\\s*\"([^\"]+)\"", in: html)
    }

    func playlistVideos(url playlistURL: String) async throws -> [Video] {
        ensureAgeCookies()
        await syncCookies()

        // Clean any legacy/cached malformed `href="..."` or `&amp;`
        var cleaned = playlistURL
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "%22", with: "\"")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let innerHref = firstCapture(pattern: "href=\"([^\"]+)\"", in: cleaned) {
            cleaned = innerHref
        }
        cleaned = cleaned.replacingOccurrences(of: "\"", with: "")

        let fallbackVKey = firstCapture(pattern: "#vkey=([^&#\\s]+)", in: cleaned)
            ?? firstCapture(pattern: "viewkey=([^&#\\s]+)", in: cleaned)
        if let hashIndex = cleaned.firstIndex(of: "#") {
            cleaned = String(cleaned[..<hashIndex])
        }

        let key = firstCapture(pattern: "/playlist/([A-Za-z0-9_-]+)", in: cleaned)
            ?? firstCapture(pattern: "[?&]pkey=([A-Za-z0-9_-]+)", in: cleaned)

        var candidateURLs: [String] = []
        if let key = key, !key.isEmpty {
            candidateURLs.append("https://www.pornhub.com/playlist/\(key)")
            candidateURLs.append("https://fr.pornhub.com/playlist/\(key)")
            if key.lowercased() == "watchlater" {
                let user = await resolvedUsername()
                if !user.isEmpty {
                    candidateURLs.append("https://www.pornhub.com/users/\(user)/videos/watchlater")
                    candidateURLs.append("https://fr.pornhub.com/users/\(user)/videos/watchlater")
                }
            }
            if let vkey = fallbackVKey, !vkey.isEmpty {
                candidateURLs.append("https://www.pornhub.com/view_video.php?viewkey=\(vkey)&pkey=\(key)")
            }
        } else if !cleaned.isEmpty {
            let abs = cleaned.hasPrefix("http") ? cleaned : (base + (cleaned.hasPrefix("/") ? cleaned : "/" + cleaned))
            candidateURLs.append(abs)
        }

        guard !candidateURLs.isEmpty else { throw ModernAPIError.invalidURL }

        var lastError: Error?
        var receivedValidPlaylistPage = false

        for candidate in candidateURLs {
            guard var req = request(absoluteURL: candidate) else { continue }
            let isWatchFallback = candidate.contains("view_video.php")
            req.setValue("https://www.pornhub.com/", forHTTPHeaderField: "Referer")
            do {
                let payload = try await data(with: req)
                let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) ?? ""
                if !isWatchFallback {
                    receivedValidPlaylistPage = true
                }
                let parsedPlaylist = HtmlParserService.shared.parsePlaylistVideos(html).filter { isStraight($0) }
                if !parsedPlaylist.isEmpty { return parsedPlaylist }

                if !isWatchFallback {
                    let parsedStandard = HtmlParserService.shared.parseVideos(html).filter { isStraight($0) }
                    if !parsedStandard.isEmpty { return parsedStandard }
                    let parsedSearch = HtmlParserService.shared.parseSearchVideosHTML(html).filter { isStraight($0) }
                    if !parsedSearch.isEmpty { return parsedSearch }
                }
            } catch {
                lastError = error
            }
        }

        if receivedValidPlaylistPage {
            return []
        }
        if let lastError = lastError {
            throw lastError
        }
        return []
    }

    private func freshCSRFToken() async -> String? {
        guard let req = request(path: "/"),
              let pageData = try? await data(with: req),
              let html = String(data: pageData, encoding: .utf8) else { return nil }
        return csrfToken(from: html)
    }

    /// V33: bidirectional cookie sync across ALL `*pornhub*` domains (`www.`, `fr.`, `.pornhub.com`),
    /// ensuring session cookies issued on `fr.pornhub.com` also work on `www.pornhub.com` and vice versa.
    private func syncCookies() async {
        ensureAgeCookies()
        await withCheckedContinuation { cont in
            AccountSession.shared.syncWebViewCookiesToHTTP { cont.resume() }
        }
        let store = WKWebsiteDataStore.default().httpCookieStore
        let allHTTPCookies = (HTTPCookieStorage.shared.cookies ?? []).filter {
            $0.domain.lowercased().contains("pornhub")
        }
        let existingPairs = Set(allHTTPCookies.map { "\($0.domain.lowercased())::\($0.name)" })
        var mirrored: [HTTPCookie] = []
        for cookie in allHTTPCookies {
            let dom = cookie.domain.lowercased()
            if (dom == "fr.pornhub.com" || dom == "www.pornhub.com"),
               !existingPairs.contains(".pornhub.com::\(cookie.name)"),
               var props = cookie.properties {
                props[.domain] = ".pornhub.com"
                if props[.expires] == nil {
                    props[.expires] = Date().addingTimeInterval(60 * 60 * 24 * 365)
                }
                if let sharedCookie = HTTPCookie(properties: props) {
                    HTTPCookieStorage.shared.setCookie(sharedCookie)
                    mirrored.append(sharedCookie)
                }
            }
        }
        for cookie in (allHTTPCookies + mirrored) {
            await withCheckedContinuation { cont in
                store.setCookie(cookie) { cont.resume() }
            }
        }
    }

    private struct VideoPageInfo {
        let videoID: Int?
        let token: String?
        let vkey: String
        let isFavourite: Bool
    }

    private func videoPageInfo(for viewKey: String) async -> VideoPageInfo? {
        guard let req = request(path: "/view_video.php", query: ["viewkey": viewKey]),
              let payload = try? await data(with: req),
              let html = String(data: payload, encoding: .utf8) else { return nil }
        let idText = firstCapture(pattern: "\"videoId\"\\s*:\\s*(\\d+)", in: html)
        let token = firstCapture(pattern: "\"token\"\\s*:\\s*\"([^\"]+)\"", in: html)
            ?? csrfToken(from: html)
        let vkey = firstCapture(pattern: "\"vkey\"\\s*:\\s*\"([^\"]+)\"", in: html)
            ?? viewKey
        let fav = firstCapture(pattern: "\"isFavourite\"\\s*:\\s*(\\d+)", in: html)
        return VideoPageInfo(videoID: Int(idText ?? ""), token: token, vkey: vkey,
                             isFavourite: (fav ?? "0") != "0")
    }

    private func postJSON(path: String, body: [String: Any], referer: String) async throws -> [String: Any] {
        guard let url = URL(string: base + path) else { throw ModernAPIError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let payload = try await data(with: req)
        return (try? JSONSerialization.jsonObject(with: payload) as? [String: Any]) ?? [:]
    }

    func toggleFavorite(viewKey: String) async -> (ok: Bool, added: Bool, message: String) {
        await syncCookies()
        guard let info = await videoPageInfo(for: viewKey),
              let id = info.videoID,
              let token = info.token else {
            return (false, false, "Page vidéo ou token indisponible")
        }
        let toggle = info.isFavourite ? "0" : "1"
        let referer = base + "/view_video.php?viewkey=\(viewKey)"
        do {
            let json = try await postJSON(path: "/video/favourite",
                                          body: ["toggle": toggle, "id": id,
                                                 "token": token, "vkey": info.vkey],
                                          referer: referer)
            if let success = json["success"] as? Bool, !success {
                return (false, false, (json["message"] as? String) ?? "Le site a refusé le favori")
            }
            if let success = json["success"] as? String, success.lowercased() == "false" {
                return (false, false, (json["message"] as? String) ?? "Le site a refusé le favori")
            }
            let added = toggle == "1"
            return (true, added, added ? "Ajouté aux favoris" : "Retiré des favoris")
        } catch {
            return (false, false, Self.shortError(error))
        }
    }

    func addVideoToPlaylist(playlistID: String, viewKey: String) async -> (ok: Bool, message: String) {
        await syncCookies()
        guard let info = await videoPageInfo(for: viewKey),
              let vid = info.videoID,
              let pid = Int(playlistID) else {
            return (false, "Playlist non modifiable ou token indisponible")
        }
        let token: String
        if let pageToken = info.token {
            token = pageToken
        } else if let homeToken = await freshCSRFToken() {
            token = homeToken
        } else {
            return (false, "Connexion ou token indisponible")
        }
        let body: [String: Any] = ["pid": pid, "vid": vid, "token": token]
        let referer = base + "/view_video.php?viewkey=\(viewKey)"
        var lastMessage = "Ajout refusé par le site"
        for path in ["/api/v2/playlist/video", "/api/v1/playlist/video"] {
            do {
                let json = try await postJSON(path: path, body: body, referer: referer)
                if let success = json["success"] as? Bool, success { return (true, "Vidéo ajoutée") }
                if let success = json["success"] as? String,
                   !success.isEmpty, success.uppercased() != "ERROR" { return (true, "Vidéo ajoutée") }
                if json["video_count"] != nil { return (true, "Vidéo ajoutée") }
                lastMessage = (json["message"] as? String) ?? "Le site a refusé l'ajout"
            } catch {
                lastMessage = Self.shortError(error)
            }
        }
        return (false, lastMessage)
    }

    // MARK: - V32/V33: native subscribe (no site screen, ever)

    func toggleSubscription(profile: ProfileResult, kind: ProfileKind) async -> (ok: Bool, message: String) {
        await syncCookies()
        guard let pageReq = request(absoluteURL: profile.path),
              let payload = try? await data(with: pageReq),
              let html = String(data: payload, encoding: .utf8) else {
            return (false, "Page du profil indisponible")
        }
        guard let jsonText = Self.firstJSONAfter("var subscribeActionObj =", in: html),
              let jsonData = jsonText.data(using: .utf8),
              let action = (try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any]) else {
            return (false, "Jeton d'abonnement introuvable")
        }
        let subscribed = Self.capture("data-subscribed=\"([^\"]*)\"", in: html) == "1"
            || Self.capture("\"isSubscribed\":(\\d+)", in: html) == "1"
        let channel = kind == .channels
        let endpoint: String?
        if channel {
            endpoint = subscribed ? action["unSubscribeFromChannelUrl"] as? String
                                  : action["subscribeToChannelUrl"] as? String
        } else {
            endpoint = subscribed ? action["unSubscribeFromUserUrl"] as? String
                                  : action["subscribeToUserUrl"] as? String
        }
        guard var path = endpoint,
              let subscriberID = Self.capture("data-button-id=\"subscribe_(\\d+)\"", in: html)
                  ?? Self.capture("data-id=\"(\\d+)\"[^>]*data-event=\"subscribe_button\"", in: html) else {
            return (false, "Identifiant d'abonnement introuvable")
        }
        if !path.contains("?") { path += "?" }
        path += "&id=\(subscriberID)"
        guard var req = request(path: path.hasPrefix("/") ? String(path.dropFirst()) : path) else {
            return (false, "URL d'abonnement invalide")
        }
        req.setValue(profile.path, forHTTPHeaderField: "Referer")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        do {
            let reply = try await data(with: req)
            let json = (try? JSONSerialization.jsonObject(with: reply) as? [String: Any]) ?? [:]
            let success = json["success"] as? String
            guard success?.uppercased() == "PASS" || (json["success"] as? Bool) == true else {
                return (false, (json["message"] as? String) ?? "Le site a refusé l'abonnement")
            }
            return (true, subscribed ? "Abonnement supprimé" : "Abonné à \(profile.name)")
        } catch {
            return (false, Self.shortError(error))
        }
    }

    private static func firstJSONAfter(_ marker: String, in text: String) -> String? {
        guard let range = text.range(of: marker) else { return nil }
        var depth = 0
        var started = false
        var inString = false
        var escaped = false
        var out = ""
        for ch in text[range.upperBound...] {
            if inString {
                out.append(ch)
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
                continue
            }
            if ch == "\"" { inString = true; out.append(ch); continue }
            if ch == "{" { depth += 1; started = true; out.append(ch); continue }
            if ch == "}" {
                depth -= 1
                out.append(ch)
                if started && depth == 0 { break }
                continue
            }
            if started { out.append(ch) }
        }
        return started ? out : nil
    }

    private static func capture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
