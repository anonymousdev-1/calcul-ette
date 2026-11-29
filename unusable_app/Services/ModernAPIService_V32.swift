//
//  ModernAPIService.swift
//  unusable_app
//
//  V28: Native async service - zero external dependencies
//  Endpoints validated under VPN on 2026-11-29:
//    /webmasters/search (orientation=straight, ordering=featured|newest|mostviewed|rating)
//    /webmasters/video_by_id, /webmasters/stars_detailed, /webmasters/categories
//    /pornstars/search, /channels/search
//    /api/v1/video/search_autocomplete (homepage token + orientation=straight)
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

    private init() {}

    // MARK: - Networking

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

    private func data(with req: URLRequest) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            URLSession.shared.dataTask(with: req) { data, resp, err in
                if let err = err { cont.resume(throwing: err); return }
                guard let data = data else { cont.resume(throwing: ModernAPIError.noData); return }
                if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
                    cont.resume(throwing: ModernAPIError.httpStatus(http.statusCode)); return
                }
                cont.resume(returning: data)
            }.resume()
        }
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
                // V32: an empty JSON answer is not an error for URLSession but
                // is a failure for the user (reported after V31 on iPhone).
                jsonVideos = try await searchVideosHTML(term: term, page: page, filters: filters)
            } else {
                jsonVideos = decoded
            }
        } catch {
            // V32 fallback: the site's own HTML search page, parsed natively.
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

    /// V32: native fallback using the site's own HTML results (`videoSearchList_*`
    /// markup), validated locally on a VPN capture: 30 videos parsed per page.
    private func searchVideosHTML(term: String, page: Int, filters: SearchFilters) async throws -> [Video] {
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

    /// V30: reads the same media definitions as the official player, then resolves
    /// the direct MP4 through /video/get_media. Everything stays inside the app.
    /// Validated under VPN on 2026-11-29: get_media requires the page cookies and
    /// `X-Requested-With: XMLHttpRequest`; the returned CDN URL requires `Referer`.
    struct StreamResolution {
        let url: URL?
        let source: String
        let detail: String
    }

    func videoStreamURL(id: String) async -> URL? {
        await resolveStream(id: id).url
    }

    /// V31: resolves a fresh stream and reports why it failed, so the player can
    /// show a useful native message instead of silently showing a black screen.
    func resolveStream(id: String) async -> StreamResolution {
        // V32: URLSession cookie storage must match the WKWebView session or
        // /video/get_media answers `[]` (verified under VPN).
        await syncCookies()
        let page = await videoPage(id: id)
        guard let html = page.html else {
            return StreamResolution(url: nil, source: "none", detail: "Page vidéo : \(page.detail).")
        }
        let definitions = Self.mediaDefinitions(in: html)
        var problems: [String] = []

        // 1. Preferred: direct MP4, exactly like the official player.
        if let endpoint = definitions.first(where: { ($0["format"] as? String) == "mp4" })?["videoUrl"] as? String,
           var req = request(absoluteURL: endpoint) {
            req.setValue("https://www.pornhub.com/view_video.php?viewkey=\(id)", forHTTPHeaderField: "Referer")
            req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            do {
                let payload = try await data(with: req)
                if let items = try? JSONSerialization.jsonObject(with: payload) as? [[String: Any]] {
                    // Prefer 720p or lower: 1080p is an 830 MB file on mobile data.
                    let ordered = items.sorted { a, b in
                        let ha = a["height"] as? Int ?? 0
                        let hb = b["height"] as? Int ?? 0
                        let wa = ha <= 720 ? 1 : 0
                        let wb = hb <= 720 ? 1 : 0
                        if wa != wb { return wa > wb }
                        return ha > hb
                    }
                    for item in ordered {
                        guard let string = item["videoUrl"] as? String, !string.isEmpty else { continue }
                        if let url = URL(string: string) {
                            return StreamResolution(url: url, source: "mp4",
                                                    detail: "MP4 \(item["height"] as? Int ?? 0)p")
                        }
                    }
                    problems.append("get_media: aucune URL")
                } else {
                    problems.append("get_media: réponse invalide")
                }
            } catch {
                problems.append("get_media: \(Self.shortError(error))")
            }
        } else {
            problems.append("get_media: endpoint absent")
        }

        // 2. Fallback: HLS master playlist (headers are injected by the loader).
        let hls = definitions
            .filter { ($0["format"] as? String) == "hls" }
            .compactMap { item -> (Int, URL)? in
                guard let string = item["videoUrl"] as? String, let url = URL(string: string) else { return nil }
                return (item["height"] as? Int ?? 0, url)
            }
            .sorted { $0.0 > $1.0 }
        if let best = hls.first(where: { $0.0 <= 720 }) ?? hls.first {
            return StreamResolution(url: best.1, source: "hls", detail: "HLS \(best.0)p")
        }
        problems.append("HLS: aucun flux")
        return StreamResolution(url: nil, source: "none", detail: problems.joined(separator: " · "))
    }

    private func videoPage(id: String) async -> (html: String?, detail: String) {
        guard var req = request(path: "/view_video.php", query: ["viewkey": id]) else { return (nil, "URL invalide") }
        req.setValue("https://www.pornhub.com/", forHTTPHeaderField: "Referer")
        do {
            let payload = try await data(with: req)
            return (String(data: payload, encoding: .utf8), "HTTP 200")
        } catch {
            return (nil, Self.shortError(error))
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

    private func jsonArray(after marker: String, in text: String) -> String? {
        guard let range = text.range(of: marker) else { return nil }
        var depth = 0
        var started = false
        var output = ""
        for ch in text[range.upperBound...] {
            if ch == "[" {
                depth += 1
                started = true
            }
            if started { output.append(ch) }
            if ch == "]" && started {
                depth -= 1
                if depth == 0 { return output }
            }
            if !started && !ch.isWhitespace && ch != "[" { return nil }
        }
        return nil
    }

    // MARK: - Profiles

    func searchProfiles(query: String, kind: ProfileKind, page: Int) async throws -> [ProfileResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        switch kind {
        case .pornstars:
            // Load the gender index once so male performers never appear in straight results.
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
            // The autocomplete endpoint exposes real model accounts (slug + name).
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

    private func accountHTML(path: String) async throws -> String {
        await syncCookies()
        var resolved = path
        if path.contains("{username}") {
            let name = await resolvedUsername()
            resolved = path.replacingOccurrences(of: "{username}", with: name)
        }
        guard let req = request(path: "/" + resolved) else { throw ModernAPIError.invalidURL }
        let data = try await data(with: req)
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    /// V32: the stored username can be an email or empty (login API sometimes
    /// omits it). The homepage always exposes the real signed-in username.
    private func resolvedUsername() async -> String {
        let stored = AccountSession.shared.accountUsername
        if !stored.isEmpty, !stored.contains("@") { return stored }
        guard let req = request(path: "/"),
              let payload = try? await data(with: req),
              let html = String(data: payload, encoding: .utf8) else { return stored }
        let patterns = ["data-username=\"([^\"]+)\"", "href=\"/users/([A-Za-z0-9_.-]+)\"",
                        "\"username\"\\s*:\\s*\"([^\"]+)\""]
        for pattern in patterns {
            if let name = firstCapture(pattern: pattern, in: html),
               !name.isEmpty, !["login", "signup"].contains(name.lowercased()) {
                if name != stored { AccountSession.shared.accountUsername = name }
                return name
            }
        }
        return stored
    }

    func accountVideos(section: AccountSection, username: String, page: Int) async throws -> [Video] {
        let basePath = section.path(username: username, page: page)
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
        for path in paths {
            do {
                let html = try await accountHTML(path: path)
                let found = HtmlParserService.shared.parseVideos(html).filter { isStraight($0) }
                if !found.isEmpty { return found }
                // V32: some account pages render the newer search-style markup.
                let alternate = HtmlParserService.shared.parseSearchVideosHTML(html).filter { isStraight($0) }
                if !alternate.isEmpty { return alternate }
            } catch { lastError = error }
        }
        if let lastError = lastError { throw lastError }
        return []
    }

    func accountPlaylists(username: String, page: Int) async throws -> [AccountPlaylist] {
        var lastError: Error?
        for path in ["users/{username}/playlists?page=\(page)", "/playlists?page=\(page)"] {
            do {
                let html = try await accountHTML(path: path.hasPrefix("/") ? String(path.dropFirst()) : path)
                let found = HtmlParserService.shared.parsePlaylists(html)
                if !found.isEmpty { return found }
            } catch { lastError = error }
        }
        if let lastError = lastError { throw lastError }
        return []
    }

    func accountSubscriptions(username: String, page: Int) async throws -> [ProfileResult] {
        var lastError: Error?
        for path in ["users/{username}/subscriptions?page=\(page)", "subscriptions",
                     "users/{username}/subscribers?page=\(page)"] {
            do {
                let html = try await accountHTML(path: path)
                let found = HtmlParserService.shared.parseSubscriptions(html).filter { !isBanned($0.name) }
                if !found.isEmpty { return found }
            } catch { lastError = error }
        }
        if let lastError = lastError { throw lastError }
        return []
    }

    // MARK: - V31: native account actions

    /// Public guard used by native playlist screens before presenting a video.
    func isVideoAllowed(_ video: Video) -> Bool {
        isStraight(video)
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
        // V32: an account cached before V31 can still hold a `view_video.php?…&pkey=N`
        // link. That page has no playlist markup — always load /playlist/N.
        var actual = playlistURL
        if let key = firstCapture(pattern: "pkey=(\\d+)", in: playlistURL)
                    ?? firstCapture(pattern: "/playlist/(\\d+)", in: playlistURL) {
            actual = base + "/playlist/" + key
        }
        guard var req = request(absoluteURL: actual) else { throw ModernAPIError.invalidURL }
        req.setValue(base + "/", forHTTPHeaderField: "Referer")
        let payload = try await data(with: req)
        let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) ?? ""
        let found = HtmlParserService.shared.parsePlaylistVideos(html).filter { isStraight($0) }
        if !found.isEmpty { return found }
        // Last resort: account pages sometimes render the standard video list.
        return HtmlParserService.shared.parseVideos(html).filter { isStraight($0) }
    }

    private func freshCSRFToken() async -> String? {
        guard let req = request(path: "/"),
              let pageData = try? await data(with: req),
              let html = String(data: pageData, encoding: .utf8) else { return nil }
        return csrfToken(from: html)
    }

    /// V32: unify both cookie stores before account calls. The native login
    /// writes into HTTPCookieStorage while `syncWebViewCookiesToHTTP` only
    /// copies WKWebView -> HTTP: without the first leg, a native login cannot
    /// see the signed-in account pages (empty favourites/subscriptions).
    private func syncCookies() async {
        guard let siteURL = URL(string: base) else { return }
        let store = WKWebsiteDataStore.default().httpCookieStore
        let httpCookies = HTTPCookieStorage.shared.cookies(for: siteURL) ?? []
        for cookie in httpCookies {
            await withCheckedContinuation { cont in
                store.setCookie(cookie) { cont.resume() }
            }
        }
        await withCheckedContinuation { cont in
            AccountSession.shared.syncWebViewCookiesToHTTP { cont.resume() }
        }
    }

    private struct VideoPageInfo {
        let videoID: Int?
        let token: String?
        let vkey: String?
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
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let payload = try await data(with: req)
        return (try? JSONSerialization.jsonObject(with: payload) as? [String: Any]) ?? [:]
    }

    /// Official mobile script `video-show-mobile.js`: POST /video/favourite with
    /// JSON {toggle, id, token, vkey}. Endpoint and payload verified under VPN.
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
            // The minified site script reads `action` ambiguously; the toggle we
            // sent is the reliable source of the resulting state.
            let added = toggle == "1"
            return (true, added, added ? "Ajouté aux favoris" : "Retiré des favoris")
        } catch {
            return (false, false, Self.shortError(error))
        }
    }

    /// The page overwrites `playlistCustomAddUrl` with /api/v2/playlist/video
    /// (verified under VPN 2026-11-29); v1 is kept as a fallback.
    func addVideoToPlaylist(playlistID: String, viewKey: String) async -> (ok: Bool, message: String) {
        await syncCookies()
        guard let info = await videoPageInfo(for: viewKey),
              let vid = info.videoID,
              let pid = Int(playlistID) else {
            return (false, "Connexion ou token indisponible")
        }
        // `??` takes an autoclosure, so an async fallback must be resolved first.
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
    // MARK: - V32: native subscribe (no site screen, ever)

    /// Official site behaviour verified under VPN 2026-11-29 (vmobile/phub.js):
    /// GET subscribeActionObj.subscribeToUserUrl|subscribeToChannelUrl + "&id=<subscriberId>".
    /// Success is JSON {"success":"PASS"}.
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
