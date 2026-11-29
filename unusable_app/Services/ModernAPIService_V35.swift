//
//  ModernAPIService_V35.swift
//  unusable_app
//
//  V35: 100% Native async service — zero WebKit dependencies, zero site screens.
//  Upgrades over V34:
//    1. Subscriptions (`accountSubscriptions`): parallel multi-tab fetch across
//       `/users/<u>/subscriptions`, `/users/<u>/pornstar_subscriptions`, and
//       `/users/<u>/channel_subscriptions` (clean unpaginated URLs on page 1),
//       `/subscriptions` video-feed creator fallback, canonical deduplication,
//       and instant sync with `AccountSession` on subscribe/unsubscribe.
//    2. Crisp 480x270 16:9 native thumbnails on Home (`trendingSections`) and
//       Search (`searchVideos`) instead of letterboxed 320x240 Webmasters thumbs,
//       plus 640x360 HD `posterURL` extraction on `VideoDetail`.
//

import Foundation

enum ModernAPIError: Error, LocalizedError {
    case invalidURL
    case noData
    case httpStatus(Int)
    case sessionExpired
    case decoding(Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "URL invalide"
        case .noData: return "Aucune donnée reçue"
        case .httpStatus(let c): return "Erreur HTTP \(c)"
        case .sessionExpired: return "Session expirée — reconnectez-vous dans l'onglet Compte."
        case .decoding(let e): return "Décodage : \(e.localizedDescription)"
        }
    }
}

final class ModernAPIService {
    static let shared = ModernAPIService()

    private var base: String { AccountSession.shared.activeBaseURL }
    private let fallbackBase = "https://www.pornhub.com"
    private let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"

    private var femaleStarsCache: [ProfileResult]?
    private var maleStarNames: Set<String> = []
    private var categoriesCache: [(id: Int, name: String)]?

    private init() {
        AccountSession.shared.ensureFreshCookies()
    }

    // MARK: - Networking

    private func request(path: String, query: [String: String] = [:], customBase: String? = nil) -> URLRequest? {
        let root = customBase ?? base
        let cleanPath = path.hasPrefix("/") ? path : "/" + path
        var comps = URLComponents(string: root + cleanPath)
        if !query.isEmpty {
            let existing = comps?.queryItems ?? []
            comps?.queryItems = existing + query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/html;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.timeoutInterval = 35
        return req
    }

    private func request(absoluteURL string: String) -> URLRequest? {
        var normalized = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasPrefix("http://") {
            normalized = "https://" + String(normalized.dropFirst(7))
        } else if normalized.hasPrefix("/") {
            normalized = base + normalized
        }
        guard let url = URL(string: normalized) else { return nil }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/html;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.timeoutInterval = 35
        return req
    }

    private func dataWithResponse(with req: URLRequest) async throws -> (Data, HTTPURLResponse?) {
        try await withCheckedThrowingContinuation { cont in
            URLSession.shared.dataTask(with: req) { data, resp, err in
                if let err = err { cont.resume(throwing: err); return }
                guard let data = data else { cont.resume(throwing: ModernAPIError.noData); return }
                let http = resp as? HTTPURLResponse
                if let host = http?.url?.host, host.hasSuffix("pornhub.com") {
                    AccountSession.shared.activeHost = host
                }
                if let http = http, http.statusCode >= 400 {
                    cont.resume(throwing: ModernAPIError.httpStatus(http.statusCode))
                    return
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
        if isBanned(video.title) { return false }
        if let cats = video.categories, cats.contains(where: { isBanned($0.category) }) { return false }
        if let tags = video.tags, tags.contains(where: { isBanned($0.tag_name) }) { return false }
        return true
    }

    private func isFemaleProfileName(_ name: String) -> Bool {
        !maleStarNames.contains(name.lowercased()) && !isBanned(name)
    }

    func isVideoAllowed(_ video: Video) -> Bool {
        isStraight(video)
    }

    // MARK: - Session verification helper

    private func htmlIndicatesLoggedIn(_ html: String) -> Bool {
        if html.contains("\"liu\":true") || html.contains("\"liu\":1") { return true }
        if firstCapture(pattern: "var\\s+liuIdOrNull\\s*=\\s*\"([^\"]+)\"", in: html) != nil { return true }
        if html.contains("id=\"headerProfileMenu\"") || html.contains("/user/logout") { return true }
        if AccountSession.shared.extractAuthenticatedUsername(from: html) != nil { return true }
        return false
    }

    private func htmlExplicitlyLoggedOut(_ html: String) -> Bool {
        if html.contains("\"liu\":false") || html.contains("var liuIdOrNull = null") {
            return !htmlIndicatesLoggedIn(html)
        }
        return false
    }

    // MARK: - Video Search (480x270 16:9 Native HTML Primary + Webmasters Fallback)

    func searchVideos(query: String, filters: SearchFilters, page: Int) async throws -> [Video] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)

        // When no strict numeric rating filter is active, prefer native HTML search/browse for crisp 480x270 16:9 thumbnails!
        if filters.minimumRating == 0 {
            if let htmlVideos = try? await searchVideosHTML(term: term, page: page, filters: filters),
               !htmlVideos.isEmpty {
                var filtered = htmlVideos.filter { v in
                    guard isStraight(v) else { return false }
                    if filters.minimumDurationMinutes > 0, durationMinutes(v.duration) < filters.minimumDurationMinutes {
                        return false
                    }
                    return true
                }
                if filters.sort == .longest {
                    filtered.sort { durationMinutes($0.duration) > durationMinutes($1.duration) }
                }
                if !filtered.isEmpty {
                    return filtered
                }
            }
        }

        return try await searchVideosWebmasters(term: term, filters: filters, page: page)
    }

    private func searchVideosWebmasters(term: String, filters: SearchFilters, page: Int) async throws -> [Video] {
        var params = ["page": "\(page)", "orientation": "straight"]
        if !term.isEmpty { params["search"] = term }
        if let cat = filters.category, !cat.isEmpty { params["category"] = cat }
        switch filters.sort {
        case .views: params["ordering"] = "mostviewed"
        case .rating: params["ordering"] = "rating"
        case .newest: params["ordering"] = "newest"
        case .longest: params["ordering"] = "mostviewed"
        case .relevant: break
        }
        guard let req = request(path: "/webmasters/search", query: params, customBase: fallbackBase) else {
            throw ModernAPIError.invalidURL
        }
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
        AccountSession.shared.ensureFreshCookies()
        var params: [String: String] = [:]
        if page > 1 { params["page"] = "\(page)" }

        let path: String
        if !term.isEmpty {
            path = "/video/search"
            params["search"] = term
            if let category = filters.category, !category.isEmpty {
                params["filter_category"] = category
            }
        } else if let category = filters.category, !category.isEmpty {
            path = "/video/search"
            params["search"] = category
        } else {
            path = "/video"
        }

        switch filters.sort {
        case .views: params["o"] = "mv"
        case .rating: params["o"] = "tr"
        case .newest: params["o"] = "cm"
        case .longest: params["o"] = "lg"
        case .relevant: break
        }
        if filters.onlyHD {
            params["hd"] = "1"
        }

        guard var pageRequest = request(path: path, query: params) else { throw ModernAPIError.invalidURL }
        pageRequest.setValue(base + "/", forHTTPHeaderField: "Referer")
        let payload = try await data(with: pageRequest)
        let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) ?? ""
        let found = HtmlParserService.shared.parseSearchVideosHTML(html)
        guard !found.isEmpty else { throw ModernAPIError.noData }
        return found
    }

    private func fetchBrowseVideosHTML(path: String, query: [String: String] = [:]) async -> [Video]? {
        AccountSession.shared.ensureFreshCookies()
        guard var req = request(path: path, query: query) else { return nil }
        req.setValue(base + "/", forHTTPHeaderField: "Referer")
        guard let payload = try? await data(with: req),
              let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) else {
            return nil
        }
        let parsed = HtmlParserService.shared.parseVideos(html).filter { isStraight($0) }
        return parsed.isEmpty ? nil : parsed
    }

    func profileVideos(name: String, page: Int) async throws -> [Video] {
        try await searchVideos(query: name, filters: SearchFilters(minimumRating: 0), page: page)
    }

    func profileVideos(for profile: ProfileResult, kind: ProfileKind, page: Int) async throws -> [Video] {
        AccountSession.shared.ensureFreshCookies()
        let baseCandidates = normalizedProfileURLCandidates(for: profile, kind: kind)
        for candidate in baseCandidates {
            let cleanBase = candidate.hasSuffix("/") ? String(candidate.dropLast()) : candidate
            let suffix = (page > 1) ? "?page=\(page)" : ""
            let videoPageURLs: [String]
            if cleanBase.lowercased().contains("/users/") {
                videoPageURLs = [
                    "\(cleanBase)/videos/public\(suffix)",
                    "\(cleanBase)/videos\(suffix)",
                    "\(cleanBase)\(suffix)"
                ]
            } else {
                videoPageURLs = [
                    "\(cleanBase)/videos\(suffix)",
                    "\(cleanBase)\(suffix)"
                ]
            }
            for vurl in videoPageURLs {
                guard var req = request(absoluteURL: vurl) else { continue }
                req.setValue(base + "/", forHTTPHeaderField: "Referer")
                if let (payload, http) = try? await dataWithResponse(with: req) {
                    let finalPath = http?.url?.path.lowercased() ?? ""
                    if finalPath == "/pornstars" || finalPath == "/channels" { continue }
                    let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) ?? ""
                    let parsed = HtmlParserService.shared.parseProfilePageVideos(html).filter { isStraight($0) }
                    if !parsed.isEmpty {
                        return parsed
                    }
                }
            }
        }
        return try await profileVideos(name: profile.name, page: page)
    }

    private func durationMinutes(_ t: String?) -> Int {
        guard let t = t else { return 0 }
        let p = t.split(separator: ":").compactMap { Int($0) }
        return p.count >= 3 ? (p[0] * 60 + p[1]) : (p.count == 2 ? p[0] : (p.count == 1 ? p[0] : 0))
    }

    func videoDetail(id: String) async throws -> Video? {
        guard let req = request(path: "/webmasters/video_by_id", query: ["id": id], customBase: fallbackBase) else {
            throw ModernAPIError.invalidURL
        }
        let data = try await data(with: req)
        return try JSONDecoder().decode(VideoResult.self, from: data).video
    }

    // MARK: - Stream resolution (multi-candidate MP4 + HLS, redirect-aware)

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
        AccountSession.shared.ensureFreshCookies()

        let page = await videoPage(id: id)
        guard let html = page.html else {
            return StreamResolution(candidates: [], source: "none", detail: "Page vidéo : \(page.detail).")
        }

        let pageReferer = page.finalURL?.absoluteString ?? "\(base)/view_video.php?viewkey=\(id)"
        let definitions = Self.mediaDefinitions(in: html)
        var candidates: [StreamCandidate] = []
        var problems: [String] = []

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
                            return (Self.parseHeight(from: item), u)
                        }
                        let ordered = parsed.sorted { a, b in
                            let wa = (a.0 <= 720 && a.0 > 0) ? 1 : 0
                            let wb = (b.0 <= 720 && wb_ok(b.0)) ? 1 : 0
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
                        if candidates.isEmpty { problems.append("get_media: liste vide") }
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

        AccountSession.shared.captureCurrentHTTPCookies()

        if let first = candidates.first {
            return StreamResolution(candidates: candidates, source: first.source, detail: first.detail)
        }
        problems.append("HLS: aucun flux")
        return StreamResolution(candidates: [], source: "none", detail: problems.joined(separator: " · "))
    }

    private func wb_ok(_ height: Int) -> Bool { height > 0 }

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
        req.setValue(base + "/", forHTTPHeaderField: "Referer")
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

    // MARK: - Profiles & Popular Directory

    func popularProfiles(kindIndex: Int, page: Int) async throws -> [ProfileResult] {
        AccountSession.shared.ensureFreshCookies()
        if maleStarNames.isEmpty { _ = try? await loadStars() }

        switch kindIndex {
        case 2: // Modèles
            var q = ["performerType": "amateur"]
            if page > 1 { q["page"] = "\(page)" }
            guard let req = request(path: "/pornstars", query: q) else {
                throw ModernAPIError.invalidURL
            }
            let html = String(data: try await data(with: req), encoding: .utf8) ?? ""
            let parsed = HtmlParserService.shared.parsePornstars(html)
                .filter { isFemaleProfileName($0.name) }
                .map { p in
                    ProfileResult(id: p.id, name: p.name, kind: .models,
                                  avatarURL: p.avatarURL, videoCountText: p.videoCountText,
                                  viewsText: p.viewsText, path: p.path)
                }
            if !parsed.isEmpty { return parsed }
            let all = try await loadStars()
            let sliceStart = max(0, (page - 1) * 40)
            guard sliceStart < all.count else { return [] }
            return Array(all[sliceStart..<min(all.count, sliceStart + 40)])

        case 3: // Chaînes
            var q = ["o": "rk"]
            if page > 1 { q["page"] = "\(page)" }
            guard let req = request(path: "/channels", query: q) else {
                throw ModernAPIError.invalidURL
            }
            let html = String(data: try await data(with: req), encoding: .utf8) ?? ""
            return HtmlParserService.shared.parseChannels(html).filter {
                !isBanned($0.name) && !isBanned($0.path)
            }

        default: // Tous (0) ou Stars (1)
            let q = page > 1 ? ["page": "\(page)"] : [:]
            guard let req = request(path: "/pornstars", query: q) else {
                throw ModernAPIError.invalidURL
            }
            let html = String(data: try await data(with: req), encoding: .utf8) ?? ""
            return HtmlParserService.shared.parsePornstars(html).filter { isFemaleProfileName($0.name) }
        }
    }

    func searchProfiles(query: String, kind: ProfileKind, page: Int) async throws -> [ProfileResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        switch kind {
        case .pornstars:
            if maleStarNames.isEmpty { _ = try? await loadStars() }
            guard let req = request(path: "/pornstars/search", query: ["search": q, "page": "\(page)"]) else {
                throw ModernAPIError.invalidURL
            }
            let html = String(data: try await data(with: req), encoding: .utf8) ?? ""
            return HtmlParserService.shared.parsePornstars(html).filter { isFemaleProfileName($0.name) }

        case .channels:
            guard let req = request(path: "/channels/search", query: ["channelSearch": q, "page": "\(page)"]) else {
                throw ModernAPIError.invalidURL
            }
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
                let cleanSlug = Self.extractProfileSlug(from: item.slug) ?? item.slug
                let path = "\(base)/model/\(cleanSlug)"
                results.append(AccountSession.normalizedSubscription(ProfileResult(
                    id: path,
                    name: item.name,
                    kind: .models,
                    avatarURL: nil,
                    videoCountText: nil,
                    viewsText: nil,
                    path: path
                )))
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
                    guard seen.insert(p.id).inserted else { continue }
                    merged.append(p)
                }
            }
            return merged.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    func loadStars() async throws -> [ProfileResult] {
        if let c = femaleStarsCache { return c }
        guard let req = request(path: "/webmasters/stars_detailed", customBase: fallbackBase) else {
            throw ModernAPIError.invalidURL
        }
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
            let rawURL = (s["star_url"] as? String) ?? ""
            let cleanPath = Self.sanitizeStarURL(rawURL, fallbackName: name)
            let thumb = s["star_thumb"] as? String
            let count = s["videos_count_all"] as? String
            res.append(AccountSession.normalizedSubscription(ProfileResult(
                id: cleanPath,
                name: name,
                kind: .pornstars,
                avatarURL: thumb,
                videoCountText: count.map { "\($0) vidéos" },
                viewsText: nil,
                path: cleanPath
            )))
        }
        maleStarNames = males
        femaleStarsCache = res
        return res
    }

    static func sanitizeStarURL(_ raw: String, fallbackName: String = "") -> String {
        if let comps = URLComponents(string: raw),
           let items = comps.queryItems,
           let slug = items.first(where: { $0.name.lowercased() == "pornstar" })?.value,
           !slug.isEmpty {
            return "https://www.pornhub.com/pornstar/\(slug)"
        }
        if !raw.isEmpty, !raw.contains("videos_overview") {
            if raw.hasPrefix("http://") {
                return "https://" + String(raw.dropFirst(7))
            }
            if raw.hasPrefix("https://") {
                return raw
            }
            if raw.hasPrefix("/") {
                return "https://www.pornhub.com" + raw
            }
        }
        let slug = fallbackName
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return slug.isEmpty ? "https://www.pornhub.com/pornstars" : "https://www.pornhub.com/pornstar/\(slug)"
    }

    static func extractProfileSlug(from text: String) -> String? {
        if let comps = URLComponents(string: text),
           let q = comps.queryItems?.first(where: { $0.name.lowercased() == "pornstar" })?.value,
           !q.isEmpty {
            return q
        }
        if let m = capture("/(?:pornstar|model|channels?|users?)/([A-Za-z0-9_.-]+)", in: text) {
            let lower = m.lowercased()
            if lower != "videos_overview" && lower != "search" && lower != "discover" {
                return m
            }
        }
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        if !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains("?"), !trimmed.contains(":") {
            return trimmed
        }
        return nil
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
        guard let req = request(path: "/webmasters/categories", customBase: fallbackBase) else {
            throw ModernAPIError.invalidURL
        }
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

    // MARK: - V35: Home Sections (Crisp 480x270 16:9 Native Thumbnails + Webmasters Fallback)

    func trendingSections() async throws -> [TrendingSection] {
        var secs: [TrendingSection] = []

        async let featuredHTML = fetchBrowseVideosHTML(path: "/")
        async let freshHTML = fetchBrowseVideosHTML(path: "/video", query: ["o": "cm"])
        async let mostHTML = fetchBrowseVideosHTML(path: "/video", query: ["o": "mv"])
        async let amateurHTML = fetchBrowseVideosHTML(path: "/video", query: ["c": "3"])
        async let topHTML = fetchBrowseVideosHTML(path: "/video", query: ["o": "tr"])

        let (featH, freshH, mostH, amatH, topH) = await (featuredHTML, freshHTML, mostHTML, amateurHTML, topHTML)

        if let v = featH, !v.isEmpty {
            secs.append(TrendingSection(title: "À la une", videos: Array(v.prefix(22)), kind: .hot))
        } else if let v = try? await searchVideosWebmasters(term: "", filters: SearchFilters(minimumRating: 0), page: 1), !v.isEmpty {
            secs.append(TrendingSection(title: "À la une", videos: Array(v.prefix(20)), kind: .hot))
        }

        if let v = freshH, !v.isEmpty {
            secs.append(TrendingSection(title: "Nouveautés du jour", videos: Array(v.prefix(22)), kind: .recentlyFeatured))
        } else if let v = try? await searchVideosWebmasters(term: "", filters: SearchFilters(sort: .newest, minimumRating: 0), page: 1), !v.isEmpty {
            secs.append(TrendingSection(title: "Nouveautés du jour", videos: Array(v.prefix(20)), kind: .recentlyFeatured))
        }

        if let v = mostH, !v.isEmpty {
            secs.append(TrendingSection(title: "Les plus vus", videos: Array(v.prefix(22)), kind: .mostViewed))
        } else if let v = try? await searchVideosWebmasters(term: "", filters: SearchFilters(sort: .views, minimumRating: 0), page: 1), !v.isEmpty {
            secs.append(TrendingSection(title: "Les plus vus", videos: Array(v.prefix(20)), kind: .mostViewed))
        }

        if let v = amatH, !v.isEmpty {
            secs.append(TrendingSection(title: "Top amateurs", videos: Array(v.prefix(22)), kind: .topAmateurs))
        } else if let v = try? await searchVideosWebmasters(term: "", filters: SearchFilters(category: "amateur", minimumRating: 0), page: 1), !v.isEmpty {
            secs.append(TrendingSection(title: "Top amateurs", videos: Array(v.prefix(20)), kind: .topAmateurs))
        }

        if let v = topH, !v.isEmpty {
            secs.append(TrendingSection(title: "Les mieux notées", videos: Array(v.prefix(22)), kind: .topChannels))
        } else if let v = try? await searchVideosWebmasters(term: "", filters: SearchFilters(sort: .rating, minimumRating: 80), page: 1), !v.isEmpty {
            secs.append(TrendingSection(title: "Les mieux notées", videos: Array(v.prefix(20)), kind: .topChannels))
        }

        return secs
    }

    // MARK: - Account (Session-Resilient with Auto-Relogin)

    func ensureUsername() async -> String {
        AccountSession.shared.ensureFreshCookies()
        return await resolvedUsername(allowRelogin: true)
    }

    private func resolvedUsername(allowRelogin: Bool) async -> String {
        let stored = AccountSession.shared.accountUsername
        if !stored.isEmpty, !stored.contains("@") {
            return stored
        }
        guard var req = request(path: "/") else { return stored }
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let payload = try? await data(with: req),
           let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) {
            if let extracted = AccountSession.shared.extractAuthenticatedUsername(from: html), !extracted.isEmpty {
                AccountSession.shared.accountUsername = extracted
                AccountSession.shared.captureCurrentHTTPCookies()
                return extracted
            }
            if allowRelogin, AccountSession.shared.isLoggedIn, htmlExplicitlyLoggedOut(html) {
                if await AccountSession.shared.silentReloginIfPossible() {
                    return await resolvedUsername(allowRelogin: false)
                }
            }
        } else if allowRelogin, AccountSession.shared.isLoggedIn {
            if await AccountSession.shared.silentReloginIfPossible() {
                return await resolvedUsername(allowRelogin: false)
            }
        }
        return AccountSession.shared.accountUsername
    }

    private func accountHTML(path: String, allowRelogin: Bool = true) async throws -> String {
        AccountSession.shared.ensureFreshCookies()

        var resolvedPath = path
        if path.contains("{username}") {
            let name = await resolvedUsername(allowRelogin: allowRelogin)
            guard !name.isEmpty, !name.contains("@") else {
                if AccountSession.shared.isLoggedIn {
                    throw ModernAPIError.sessionExpired
                }
                throw ModernAPIError.noData
            }
            resolvedPath = path.replacingOccurrences(of: "{username}", with: name)
        }

        let normalized = resolvedPath.hasPrefix("/") ? resolvedPath : "/" + resolvedPath
        guard var req = request(path: normalized) else { throw ModernAPIError.invalidURL }
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue(base + "/", forHTTPHeaderField: "Referer")

        do {
            let payload = try await data(with: req)
            let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) ?? ""
            AccountSession.shared.captureCurrentHTTPCookies()

            if allowRelogin, AccountSession.shared.isLoggedIn, htmlExplicitlyLoggedOut(html) {
                if await AccountSession.shared.silentReloginIfPossible() {
                    return try await accountHTML(path: path, allowRelogin: false)
                }
            }
            return html
        } catch let ModernAPIError.httpStatus(code) where (code == 404 || code == 401 || code == 403) && AccountSession.shared.isLoggedIn {
            if allowRelogin, await AccountSession.shared.silentReloginIfPossible() {
                return try await accountHTML(path: path, allowRelogin: false)
            }
            if normalized.contains("/videos/recent") {
                throw ModernAPIError.sessionExpired
            }
            throw ModernAPIError.httpStatus(code)
        }
    }

    func accountVideos(section: AccountSection, username: String, page: Int) async throws -> [Video] {
        let effectiveUser = (username.isEmpty || username.contains("@")) ? "{username}" : username
        let basePath = section.path(username: effectiveUser, page: page)
        let paths: [String]
        switch section {
        case .favorites:
            paths = (page == 1)
                ? ["users/\(effectiveUser)/videos/favorites", basePath]
                : [basePath]
        case .history:
            paths = (page == 1)
                ? ["users/\(effectiveUser)/videos/recent", "users/\(effectiveUser)/videos/recent?page=\(page)"]
                : ["users/\(effectiveUser)/videos/recent?page=\(page)"]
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
            } catch {
                lastError = error
            }
        }
        if !gotValidHTML, let lastError = lastError { throw lastError }
        return []
    }

    func accountPlaylists(username: String, page: Int) async throws -> [AccountPlaylist] {
        let pageSuffix = page > 1 ? "?page=\(page)" : ""
        let paths = [
            "users/{username}/playlists\(pageSuffix)",
            "users/{username}/playlists/private\(pageSuffix)",
            "users/{username}/playlists/public\(pageSuffix)"
        ]
        var merged: [AccountPlaylist] = []
        var seen = Set<String>()
        var lastError: Error?
        var gotAnyPage = false
        var sawLoggedOutHTML = false

        for path in paths {
            do {
                let html = try await accountHTML(path: path)
                gotAnyPage = true
                if htmlExplicitlyLoggedOut(html) { sawLoggedOutHTML = true }
                let found = HtmlParserService.shared.parsePlaylists(html)
                for p in found where seen.insert(p.id).inserted {
                    merged.append(p)
                }
            } catch {
                lastError = error
            }
        }
        if !merged.isEmpty { return merged }
        if sawLoggedOutHTML, AccountSession.shared.isLoggedIn {
            throw ModernAPIError.sessionExpired
        }
        if !gotAnyPage, let lastError = lastError { throw lastError }
        return []
    }

    // MARK: - V35: Subscriptions (Parallel 3-Tab Fetch + Logged-In Resilient Parsing + Sync Cache)

    func accountSubscriptions(username: String, page: Int) async throws -> [ProfileResult] {
        let resolvedUser = (username.isEmpty || username.contains("@")) ? await ensureUsername() : username
        guard !resolvedUser.isEmpty, !resolvedUser.contains("@") else {
            let localOnly = AccountSession.shared.mergeServerSubscriptions([], username: nil, includeLocalAdditions: page == 1)
            if !localOnly.isEmpty { return localOnly }
            if AccountSession.shared.isLoggedIn { throw ModernAPIError.sessionExpired }
            return []
        }

        let pageSuffix = (page > 1) ? "?page=\(page)" : ""
        let orderedSubPaths: [(Int, String)] = [
            (0, "users/\(resolvedUser)/subscriptions\(pageSuffix)"),
            (1, "users/\(resolvedUser)/pornstar_subscriptions\(pageSuffix)"),
            (2, "users/\(resolvedUser)/channel_subscriptions\(pageSuffix)")
        ]

        struct SubTabOutcome {
            let order: Int
            let items: [ProfileResult]
            let succeeded: Bool
            let loggedOut: Bool
            let error: Error?
        }

        let outcomes: [SubTabOutcome] = await withTaskGroup(of: SubTabOutcome.self) { group in
            for (order, subPath) in orderedSubPaths {
                group.addTask {
                    do {
                        let html = try await self.accountHTML(path: subPath)
                        let loggedOut = self.htmlExplicitlyLoggedOut(html)
                        let parsed = HtmlParserService.shared
                            .parseSubscriptions(html, excludingUsername: resolvedUser)
                            .filter { !self.isBanned($0.name) && !self.isBanned($0.path) }
                        return SubTabOutcome(order: order, items: parsed, succeeded: true, loggedOut: loggedOut, error: nil)
                    } catch {
                        return SubTabOutcome(order: order, items: [], succeeded: false, loggedOut: false, error: error)
                    }
                }
            }
            var collected: [SubTabOutcome] = []
            for await r in group { collected.append(r) }
            return collected.sorted { $0.order < $1.order }
        }

        var merged: [ProfileResult] = []
        var indexByID: [String: Int] = [:]
        var gotAnyPage = false
        var allLoggedOut = true
        var lastError: Error?

        for outcome in outcomes {
            if outcome.succeeded {
                gotAnyPage = true
                if !outcome.loggedOut { allLoggedOut = false }
                for item in outcome.items {
                    if let existingIdx = indexByID[item.id] {
                        let cur = merged[existingIdx]
                        if (cur.avatarURL ?? "").isEmpty, let av = item.avatarURL, !av.isEmpty {
                            merged[existingIdx] = ProfileResult(
                                id: cur.id,
                                name: cur.name,
                                kind: cur.kind,
                                avatarURL: av,
                                videoCountText: cur.videoCountText ?? item.videoCountText,
                                viewsText: cur.viewsText ?? item.viewsText,
                                path: cur.path
                            )
                        }
                    } else {
                        indexByID[item.id] = merged.count
                        merged.append(item)
                    }
                }
            } else if let err = outcome.error {
                lastError = err
            }
        }

        // Secondary fallback on page 1: check `/subscriptions` video feed if profile sub-tabs yielded 0 items
        if page == 1, merged.isEmpty {
            if let feedHTML = try? await accountHTML(path: "subscriptions") {
                gotAnyPage = true
                if !htmlExplicitlyLoggedOut(feedHTML) { allLoggedOut = false }
                let feedCreators = HtmlParserService.shared
                    .parseSubscriptionFeedCreators(feedHTML, excludingUsername: resolvedUser)
                    .filter { !isBanned($0.name) && !isBanned($0.path) }
                for creator in feedCreators where indexByID[creator.id] == nil {
                    indexByID[creator.id] = merged.count
                    merged.append(creator)
                }
            }
        }

        // Merge with per-account local sync store so newly subscribed profiles appear with zero CDN lag
        let synchronized = AccountSession.shared.mergeServerSubscriptions(
            merged,
            username: resolvedUser,
            includeLocalAdditions: page == 1
        )
        if !synchronized.isEmpty {
            return synchronized
        }

        if gotAnyPage, allLoggedOut, AccountSession.shared.isLoggedIn {
            throw ModernAPIError.sessionExpired
        }
        if !gotAnyPage, let lastError = lastError {
            throw lastError
        }
        return []
    }

    // MARK: - Playlist videos

    func playlistVideos(url playlistURL: String) async throws -> [Video] {
        try await fetchPlaylistVideos(url: playlistURL, allowRelogin: true)
    }

    private func fetchPlaylistVideos(url playlistURL: String, allowRelogin: Bool) async throws -> [Video] {
        AccountSession.shared.ensureFreshCookies()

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
            candidateURLs.append("\(base)/playlist/\(key)")
            if base != "https://fr.pornhub.com" {
                candidateURLs.append("https://fr.pornhub.com/playlist/\(key)")
            }
            if base != "https://www.pornhub.com" {
                candidateURLs.append("https://www.pornhub.com/playlist/\(key)")
            }
            if let vkey = fallbackVKey, !vkey.isEmpty {
                candidateURLs.append("\(base)/view_video.php?viewkey=\(vkey)&pkey=\(key)")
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
            req.cachePolicy = .reloadIgnoringLocalCacheData
            let isWatchFallback = candidate.contains("view_video.php")
            req.setValue(base + "/", forHTTPHeaderField: "Referer")
            do {
                let payload = try await data(with: req)
                let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) ?? ""
                AccountSession.shared.captureCurrentHTTPCookies()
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
        if allowRelogin, AccountSession.shared.isLoggedIn {
            if await AccountSession.shared.silentReloginIfPossible() {
                return try await fetchPlaylistVideos(url: playlistURL, allowRelogin: false)
            }
        }
        if let lastError = lastError {
            throw lastError
        }
        return []
    }

    // MARK: - Watch Page Info (`VIDEO_SHOW` + `liuIdOrNull` + `posterURL` 640x360 HD)

    private struct VideoPageInfo {
        let videoID: Int
        let token: String
        let vkey: String
        let favoritePath: String
        let isFavourite: Bool
        let isLoggedInOnServer: Bool
        let liuId: String?
        let posterURL: String?
        let finalURL: URL
        let origin: String
    }

    private func fetchWatchPageInfo(for viewKey: String, allowRelogin: Bool = true) async -> VideoPageInfo? {
        AccountSession.shared.ensureFreshCookies()
        guard var req = request(path: "/view_video.php", query: ["viewkey": viewKey]) else { return nil }
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue(base + "/", forHTTPHeaderField: "Referer")

        guard let (payload, http) = try? await dataWithResponse(with: req),
              let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) else {
            return nil
        }

        let finalURL = http?.url ?? URL(string: "\(base)/view_video.php?viewkey=\(viewKey)")!
        let originHost = finalURL.host ?? AccountSession.shared.activeHost
        let origin = "https://\(originHost)"

        var videoID: Int?
        var token: String?
        var vkey = viewKey
        var favoritePath = "/video/favourite"
        var isFavourite = false
        var liu = false

        let rawPoster = firstCapture(pattern: "property=\"og:image\"\\s+content=\"(https?://[^\"]+)\"", in: html)
            ?? firstCapture(pattern: "\"image_url\"\\s*:\\s*\"(https?:\\\\/\\\\/[^\"]+)\"", in: html)?.replacingOccurrences(of: "\\/", with: "/")
        let posterURL = rawPoster?.replacingOccurrences(of: "&amp;", with: "&")

        if let vsText = Self.firstJSONAfter("var VIDEO_SHOW =", in: html),
           let vsData = vsText.data(using: .utf8),
           let vs = (try? JSONSerialization.jsonObject(with: vsData)) as? [String: Any] {
            if let id = vs["videoId"] as? Int { videoID = id }
            else if let ids = vs["videoId"] as? String { videoID = Int(ids) }
            token = vs["token"] as? String
            if let vk = vs["vkey"] as? String, !vk.isEmpty { vkey = vk }
            if let fp = vs["favoriteUrl"] as? String, !fp.isEmpty { favoritePath = fp }
            if let favInt = vs["isFavourite"] as? Int { isFavourite = favInt != 0 }
            else if let favBool = vs["isFavourite"] as? Bool { isFavourite = favBool }
            else if let favStr = vs["isFavourite"] as? String { isFavourite = (favStr != "0" && favStr.lowercased() != "false") }
            if let liuBool = vs["liu"] as? Bool { liu = liuBool }
            else if let liuInt = vs["liu"] as? Int { liu = liuInt != 0 }
        } else {
            if let idText = firstCapture(pattern: "\"videoId\"\\s*:\\s*(\\d+)", in: html) {
                videoID = Int(idText)
            }
            token = firstCapture(pattern: "\"token\"\\s*:\\s*\"([^\"]+)\"", in: html)
                ?? csrfToken(from: html)
            if let favText = firstCapture(pattern: "\"isFavourite\"\\s*:\\s*(\\d+)", in: html) {
                isFavourite = favText != "0"
            }
            liu = htmlIndicatesLoggedIn(html)
        }

        let liuId = firstCapture(pattern: "var\\s+liuIdOrNull\\s*=\\s*\"([^\"]+)\"", in: html)
        if liuId != nil { liu = true }

        if allowRelogin, AccountSession.shared.isLoggedIn, !liu {
            if await AccountSession.shared.silentReloginIfPossible() {
                return await fetchWatchPageInfo(for: viewKey, allowRelogin: false)
            }
        }

        AccountSession.shared.captureCurrentHTTPCookies()
        guard let resolvedID = videoID, let resolvedToken = token, !resolvedToken.isEmpty else {
            return nil
        }

        return VideoPageInfo(
            videoID: resolvedID,
            token: resolvedToken,
            vkey: vkey,
            favoritePath: favoritePath,
            isFavourite: isFavourite,
            isLoggedInOnServer: liu,
            liuId: liuId,
            posterURL: posterURL,
            finalURL: finalURL,
            origin: origin
        )
    }

    func videoWatchState(viewKey: String) async -> (isFavourite: Bool, isLoggedInOnServer: Bool, posterURL: String?)? {
        guard let info = await fetchWatchPageInfo(for: viewKey, allowRelogin: false) else { return nil }
        return (info.isFavourite, info.isLoggedInOnServer, info.posterURL)
    }

    private func postJSON(url: URL,
                          body: [String: Any],
                          origin: String,
                          referer: String,
                          liuId: String?) async throws -> [String: Any] {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.setValue(origin, forHTTPHeaderField: "Origin")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        if let liuId = liuId, !liuId.isEmpty {
            req.setValue(liuId, forHTTPHeaderField: "__m")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let payload = try await data(with: req)
        AccountSession.shared.captureCurrentHTTPCookies()
        return (try? JSONSerialization.jsonObject(with: payload) as? [String: Any]) ?? [:]
    }

    // MARK: - Favorites

    func toggleFavorite(viewKey: String) async -> (ok: Bool, added: Bool, message: String) {
        guard let info = await fetchWatchPageInfo(for: viewKey, allowRelogin: true) else {
            return (false, false, "Page vidéo ou jeton indisponible.")
        }
        guard info.isLoggedInOnServer else {
            return (false, false, "Session expirée — reconnectez-vous dans l'onglet Compte.")
        }

        let targetAdd = !info.isFavourite
        let toggle = targetAdd ? "1" : "0"
        guard let favURL = URL(string: info.favoritePath, relativeTo: info.finalURL)?.absoluteURL else {
            return (false, false, "URL de favori invalide.")
        }

        do {
            let json = try await postJSON(
                url: favURL,
                body: [
                    "toggle": toggle,
                    "id": info.videoID,
                    "token": info.token,
                    "vkey": info.vkey
                ],
                origin: info.origin,
                referer: info.finalURL.absoluteString,
                liuId: info.liuId
            )
            if let sBool = json["success"] as? Bool, !sBool {
                return (false, false, (json["message"] as? String) ?? "Le serveur a refusé le favori.")
            }
            if let sStr = json["success"] as? String, sStr.lowercased() == "false" {
                return (false, false, (json["message"] as? String) ?? "Le serveur a refusé le favori.")
            }
            let added: Bool
            if let action = (json["action"] as? String)?.lowercased() {
                added = (action == "remove") ? true : (action == "add" ? false : targetAdd)
            } else {
                added = targetAdd
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .didUpdateAccountFavorites, object: nil)
            }
            return (true, added, added ? "Ajouté aux favoris" : "Retiré des favoris")
        } catch {
            return (false, false, Self.shortError(error))
        }
    }

    // MARK: - Add to Playlist (Watch Later + Custom + Create New Playlist)

    func addVideoToPlaylist(playlistID: String, viewKey: String) async -> (ok: Bool, message: String) {
        guard let info = await fetchWatchPageInfo(for: viewKey, allowRelogin: true) else {
            return (false, "Page vidéo ou jeton indisponible.")
        }
        guard info.isLoggedInOnServer else {
            return (false, "Session expirée — reconnectez-vous dans l'onglet Compte.")
        }

        let isWatchLater = playlistID.lowercased() == "watchlater"
        let endpoints: [String]
        let body: [String: Any]

        if isWatchLater {
            endpoints = ["/api/v2/playlist/video_add_watchlater", "/api/v1/playlist/video_add_watchlater"]
            body = ["vid": info.videoID, "token": info.token]
        } else {
            guard let pid = Int(playlistID) else {
                return (false, "Identifiant de playlist invalide.")
            }
            endpoints = ["/api/v2/playlist/video", "/api/v1/playlist/video"]
            body = ["pid": pid, "vid": info.videoID, "token": info.token]
        }

        var lastMessage = "Ajout refusé par le serveur."
        for path in endpoints {
            guard let targetURL = URL(string: info.origin + path) else { continue }
            do {
                let json = try await postJSON(
                    url: targetURL,
                    body: body,
                    origin: info.origin,
                    referer: info.finalURL.absoluteString,
                    liuId: info.liuId
                )
                if let sBool = json["success"] as? Bool, sBool {
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .didUpdateAccountPlaylists, object: nil)
                    }
                    return (true, isWatchLater ? "Ajouté à « À regarder plus tard »" : "Vidéo ajoutée à la playlist")
                }
                if let sStr = json["success"] as? String, !sStr.isEmpty, sStr.uppercased() != "ERROR", sStr.lowercased() != "false" {
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .didUpdateAccountPlaylists, object: nil)
                    }
                    return (true, isWatchLater ? "Ajouté à « À regarder plus tard »" : "Vidéo ajoutée à la playlist")
                }
                if json["video_count"] != nil {
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .didUpdateAccountPlaylists, object: nil)
                    }
                    return (true, isWatchLater ? "Ajouté à « À regarder plus tard »" : "Vidéo ajoutée à la playlist")
                }
                if let msg = json["message"] as? String, !msg.isEmpty {
                    lastMessage = msg
                } else if let toaster = json["toaster"] as? [String: Any], let tmsg = toaster["message"] as? String, !tmsg.isEmpty {
                    lastMessage = tmsg
                }
            } catch {
                lastMessage = Self.shortError(error)
            }
        }
        return (false, lastMessage)
    }

    func createPlaylistAndAddVideo(title: String, isPrivate: Bool, viewKey: String) async -> (ok: Bool, message: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (false, "Veuillez donner un titre à la playlist.") }
        guard let info = await fetchWatchPageInfo(for: viewKey, allowRelogin: true) else {
            return (false, "Page vidéo ou jeton indisponible.")
        }
        guard info.isLoggedInOnServer else {
            return (false, "Session expirée — reconnectez-vous dans l'onglet Compte.")
        }

        let status = isPrivate ? "private" : "public"
        let formPairs: [(String, String)] = [
            ("title", trimmed),
            ("tags", trimmed.lowercased()),
            ("description", ""),
            ("status", status),
            ("token", info.token)
        ]
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        let encodedBody = formPairs.map { k, v in
            "\(k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&")

        for path in ["/api/v2/playlist/create", "/api/v1/playlist/create"] {
            guard let url = URL(string: info.origin + path) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = 30
            req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(info.origin, forHTTPHeaderField: "Origin")
            req.setValue(info.finalURL.absoluteString, forHTTPHeaderField: "Referer")
            req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            if let liuId = info.liuId, !liuId.isEmpty {
                req.setValue(liuId, forHTTPHeaderField: "__m")
            }
            req.httpBody = encodedBody.data(using: .utf8)

            if let payload = try? await data(with: req),
               let json = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] {
                AccountSession.shared.captureCurrentHTTPCookies()
                var createdID: String?
                if let idInt = json["id"] as? Int { createdID = String(idInt) }
                else if let idStr = json["id"] as? String, !idStr.isEmpty { createdID = idStr }
                else if let dataObj = json["data"] as? [String: Any] {
                    if let idInt = dataObj["id"] as? Int { createdID = String(idInt) }
                    else if let idStr = dataObj["id"] as? String { createdID = idStr }
                }
                if let pid = createdID {
                    return await addVideoToPlaylist(playlistID: pid, viewKey: viewKey)
                }
            }
        }
        return (false, "Impossible de créer la playlist.")
    }

    // MARK: - Native Subscribe (Synced with AccountSession Cache)

    struct ProfileSubscribeState {
        let isSubscribed: Bool
        let canSubscribe: Bool
        let avatarURL: String?
        let subscribersText: String?
    }

    private struct LoadedProfileSubscribePage {
        let html: String
        let finalURL: URL
        let origin: String
        let actionObj: [String: Any]
        let subscriberID: String
        let isSubscribed: Bool
        let isChannel: Bool
        let isLoggedInOnServer: Bool
        let liuId: String?
        let avatarURL: String?
        let subscribersText: String?
    }

    private func normalizedProfileURLCandidates(for profile: ProfileResult, kind: ProfileKind) -> [String] {
        var candidates: [String] = []

        let rawPath = profile.path.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawPath.isEmpty {
            let sanitized = Self.sanitizeStarURL(rawPath, fallbackName: profile.name)
            if !sanitized.hasSuffix("/pornstars") && !sanitized.hasSuffix("/models") && !sanitized.hasSuffix("/channels") {
                candidates.append(sanitized)
            }
        }

        if let slug = Self.extractProfileSlug(from: rawPath) ?? Self.extractProfileSlug(from: profile.id) {
            let orderedPrefixes: [String]
            switch kind {
            case .channels:
                orderedPrefixes = ["/channels/", "/pornstar/", "/model/", "/users/"]
            case .pornstars:
                orderedPrefixes = ["/pornstar/", "/model/", "/channels/", "/users/"]
            case .models:
                orderedPrefixes = ["/model/", "/pornstar/", "/users/", "/channels/"]
            }
            for prefix in orderedPrefixes {
                let candidate = base + prefix + slug
                if !candidates.contains(candidate) {
                    candidates.append(candidate)
                }
            }
        }

        return candidates
    }

    private func loadProfileSubscribePage(for profile: ProfileResult,
                                          kind: ProfileKind,
                                          requireAuth: Bool,
                                          allowRelogin: Bool = true) async -> LoadedProfileSubscribePage? {
        AccountSession.shared.ensureFreshCookies()
        let candidates = normalizedProfileURLCandidates(for: profile, kind: kind)

        for candidate in candidates {
            guard var req = request(absoluteURL: candidate) else { continue }
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue(base + "/", forHTTPHeaderField: "Referer")

            guard let (payload, http) = try? await dataWithResponse(with: req),
                  let html = String(data: payload, encoding: .utf8) ?? String(data: payload, encoding: .isoLatin1) else {
                continue
            }

            let finalURL = http?.url ?? URL(string: candidate)!
            let lowerFinalPath = finalURL.path.lowercased()
            if lowerFinalPath == "/pornstars" || lowerFinalPath == "/channels" || lowerFinalPath == "/" {
                continue
            }

            let loggedIn = htmlIndicatesLoggedIn(html)
            if requireAuth, allowRelogin, AccountSession.shared.isLoggedIn, !loggedIn {
                if await AccountSession.shared.silentReloginIfPossible() {
                    return await loadProfileSubscribePage(for: profile, kind: kind, requireAuth: requireAuth, allowRelogin: false)
                }
            }

            guard let jsonText = Self.firstJSONAfter("var subscribeActionObj =", in: html),
                  let jsonData = jsonText.data(using: .utf8),
                  let action = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any] else {
                continue
            }

            let subscriberID = Self.capture("class=\"[^\"]*(?:js-cpp-subscribe-btn|ctaListItem\\s+subscribeButton)[^\"]*\"[^>]*data-button-id=\"subscribe_(\\d+)\"", in: html)
                ?? Self.capture("data-label=\"subscribe_button\"[^>]*data-id=\"(\\d+)\"", in: html)
                ?? Self.capture("data-id=\"(\\d+)\"[^>]*data-label=\"subscribe_button\"", in: html)
                ?? Self.capture("data-button-id=\"subscribe_(\\d+)\"", in: html)

            guard let subID = subscriberID, !subID.isEmpty else { continue }

            let idPattern = "data-id=\"\(NSRegularExpression.escapedPattern(for: subID))\"[^>]*data-subscribed=\"(\\d+)\""
            let revPattern = "data-subscribed=\"(\\d+)\"[^>]*data-id=\"\(NSRegularExpression.escapedPattern(for: subID))\""
            let subFlag = Self.capture(idPattern, in: html)
                ?? Self.capture(revPattern, in: html)
                ?? Self.capture("data-subscribed=\"(\\d+)\"", in: html)
            let isSubscribed = (subFlag == "1")

            let isChannel = lowerFinalPath.contains("/channel")
            let originHost = finalURL.host ?? AccountSession.shared.activeHost
            let liuId = firstCapture(pattern: "var\\s+liuIdOrNull\\s*=\\s*\"([^\"]+)\"", in: html)
            let headerInfo = HtmlParserService.shared.extractProfileHeaderInfo(from: html)

            AccountSession.shared.captureCurrentHTTPCookies()

            return LoadedProfileSubscribePage(
                html: html,
                finalURL: finalURL,
                origin: "https://\(originHost)",
                actionObj: action,
                subscriberID: subID,
                isSubscribed: isSubscribed,
                isChannel: isChannel,
                isLoggedInOnServer: loggedIn || liuId != nil,
                liuId: liuId,
                avatarURL: headerInfo.avatarURL,
                subscribersText: headerInfo.subscribersText
            )
        }
        return nil
    }

    func profilePageStatus(for profile: ProfileResult, kind: ProfileKind) async -> ProfileSubscribeState? {
        guard let loaded = await loadProfileSubscribePage(for: profile, kind: kind, requireAuth: false, allowRelogin: false) else {
            return nil
        }
        return ProfileSubscribeState(
            isSubscribed: loaded.isSubscribed,
            canSubscribe: true,
            avatarURL: loaded.avatarURL,
            subscribersText: loaded.subscribersText
        )
    }

    func toggleSubscription(profile: ProfileResult, kind: ProfileKind) async -> (ok: Bool, isSubscribed: Bool, message: String) {
        guard let page = await loadProfileSubscribePage(for: profile, kind: kind, requireAuth: true, allowRelogin: true) else {
            return (false, false, "Bouton ou jeton d'abonnement introuvable pour ce profil.")
        }
        guard page.isLoggedInOnServer else {
            return (false, page.isSubscribed, "Session expirée — reconnectez-vous dans l'onglet Compte.")
        }

        let endpointRaw: String?
        if page.isChannel {
            endpointRaw = page.isSubscribed
                ? (page.actionObj["unSubscribeFromChannelUrl"] as? String)
                : (page.actionObj["subscribeToChannelUrl"] as? String)
        } else {
            endpointRaw = page.isSubscribed
                ? (page.actionObj["unSubscribeFromUserUrl"] as? String)
                : (page.actionObj["subscribeToUserUrl"] as? String)
        }

        guard var endpoint = endpointRaw, !endpoint.isEmpty else {
            return (false, page.isSubscribed, "Lien d'abonnement indisponible.")
        }
        endpoint += endpoint.contains("?") ? "&id=\(page.subscriberID)" : "?id=\(page.subscriberID)"

        guard let targetURL = URL(string: endpoint, relativeTo: page.finalURL)?.absoluteURL else {
            return (false, page.isSubscribed, "URL d'abonnement invalide.")
        }

        var req = URLRequest(url: targetURL)
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 25
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("fr-FR,fr;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.setValue(page.finalURL.absoluteString, forHTTPHeaderField: "Referer")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        if let liuId = page.liuId, !liuId.isEmpty {
            req.setValue(liuId, forHTTPHeaderField: "__m")
        }

        do {
            let reply = try await data(with: req)
            AccountSession.shared.captureCurrentHTTPCookies()
            let json = (try? JSONSerialization.jsonObject(with: reply) as? [String: Any]) ?? [:]
            let successStr = (json["success"] as? String)?.uppercased()
            let successBool = json["success"] as? Bool
            guard successStr == "PASS" || successBool == true else {
                let msg = (json["message"] as? String) ?? "Le serveur a refusé l'abonnement."
                return (false, page.isSubscribed, msg)
            }
            let newState = !page.isSubscribed
            let resolvedKind: ProfileKind = page.isChannel ? .channels : (page.finalURL.path.lowercased().contains("/pornstar/") ? .pornstars : kind)
            let enrichedProfile = ProfileResult(
                id: profile.id,
                name: profile.name,
                kind: resolvedKind,
                avatarURL: (profile.avatarURL?.isEmpty == false) ? profile.avatarURL : page.avatarURL,
                videoCountText: profile.videoCountText,
                viewsText: profile.viewsText ?? page.subscribersText.map { "\($0) abonnés" },
                path: page.finalURL.absoluteString
            )
            AccountSession.shared.recordSubscriptionChange(enrichedProfile, isSubscribed: newState)

            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .didUpdateAccountSubscriptions, object: nil)
            }
            return (true, newState, newState ? "Abonné à \(profile.name)" : "Désabonné de \(profile.name)")
        } catch {
            return (false, page.isSubscribed, Self.shortError(error))
        }
    }

    // MARK: - String / JSON Parsing Helpers

    private func firstCapture(pattern: String, in text: String) -> String? {
        Self.capture(pattern, in: text)
    }

    private func csrfToken(from html: String) -> String? {
        Self.capture("name=\"token\"\\s+value=\"([^\"]+)\"", in: html)
            ?? Self.capture("var token\\s*=\\s*\"([^\"]+)\"", in: html)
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
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1,
              match.range(at: 1).location != NSNotFound else { return nil }
        return ns.substring(with: match.range(at: 1))
    }
}
