//
//  ModernAPIService.swift
//  unusable_app
//
//  V28: Native async service - zero external dependencies
//

import Foundation

enum ModernAPIError: Error, LocalizedError {
    case invalidURL, noData, httpStatus(Int), decoding(Error)
    
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid URL"
        case .noData: return "No data"
        case .httpStatus(let c): return "HTTP \(c)"
        case .decoding(let e): return "Decode: \(e.localizedDescription)"
        }
    }
}

final class ModernAPIService {
    static let shared = ModernAPIService()
    
    private let base = "https://www.pornhub.com"
    private let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"
    private var starsCache: [ProfileResult]?
    private var categoriesCache: [(id: Int, name: String)]?
    
    private init() {}
    
    private func request(path: String, query: [String: String] = [:]) -> URLRequest? {
        var comps = URLComponents(string: base + path)
        comps?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/html;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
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
    
    // MARK: - Video Search
    
    func searchVideos(query: String, filters: SearchFilters, page: Int) async throws -> [Video] {
        var params = ["page": "\(page)", "rating": "\(filters.minimumRating)"]
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { params["search"] = query }
        if let cat = filters.category, !cat.isEmpty { params["category"] = cat }
        switch filters.sort {
        case .views: params["o"] = "v"
        case .rating: params["o"] = "r"
        case .newest: params["o"] = "d"
        default: break
        }
        guard let req = request(path: "/webmasters/search", query: params) else { throw ModernAPIError.invalidURL }
        let data = try await self.data(with: req)
        let resp = try JSONDecoder().decode(VideosResponseModel.self, from: data)
        var videos = resp.videos.filter { v in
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
    
    private func durationMinutes(_ t: String?) -> Int {
        guard let t = t else { return 0 }
        let p = t.split(separator: ":").compactMap { Int($0) }
        return p.count >= 2 ? p[0]*60 + p[1] : (p.count == 1 ? p[0] : 0)
    }
    
    func videoDetail(id: String) async throws -> Video? {
        guard let req = request(path: "/webmasters/video_by_id", query: ["id": id]) else { throw ModernAPIError.invalidURL }
        let data = try await data(with: req)
        return try JSONDecoder().decode(VideoResult.self, from: data).video
    }
    
    // MARK: - Profiles
    
    func searchProfiles(query: String, kind: ProfileKind, page: Int) async throws -> [ProfileResult] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        switch kind {
        case .pornstars:
            guard let req = request(path: "/pornstars/search", query: ["search": query, "page": "\(page)"]) else { throw ModernAPIError.invalidURL }
            let html = String(data: try await data(with: req), encoding: .utf8) ?? ""
            return HtmlParserService.shared.parseProfiles(html, kind: .pornstars)
        case .channels:
            guard let req = request(path: "/channels/search", query: ["channelSearch": query, "page": "\(page)"]) else { throw ModernAPIError.invalidURL }
            let html = String(data: try await data(with: req), encoding: .utf8) ?? ""
            return HtmlParserService.shared.parseProfiles(html, kind: .channels)
        case .models:
            let stars = try await loadStars()
            return Array(stars.filter { $0.name.localizedCaseInsensitiveContains(query) }.prefix(80))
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
                    let key = p.name.lowercased() + "|" + p.path
                    guard seen.insert(key).inserted else { continue }
                    merged.append(p)
                }
            }
            return merged.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }
    
    private func loadStars() async throws -> [ProfileResult] {
        if let c = starsCache { return c }
        guard let req = request(path: "/webmasters/stars_detailed") else { throw ModernAPIError.invalidURL }
        let data = try await data(with: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let stars = json["stars"] as? [[String: Any]] else { throw ModernAPIError.noData }
        var res: [ProfileResult] = []
        for item in stars {
            guard let s = item["star"] as? [String: Any],
                  let name = s["star_name"] as? String, !name.isEmpty else { continue }
            let path = (s["star_url"] as? String) ?? ""
            let thumb = s["star_thumb"] as? String
            let count = s["videos_count_all"] as? String
            res.append(ProfileResult(id: path.isEmpty ? name : path, name: name, kind: .models,
                                     avatarURL: thumb, videoCountText: count, viewsText: nil,
                                     path: path.isEmpty ? "https://www.pornhub.com/models" : path))
        }
        starsCache = res
        return res
    }
    
    // MARK: - Autocomplete
    
    func searchSuggestions(query: String) async throws -> SearchSuggestions {
        let t = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return SearchSuggestions() }
        guard let token = AccountSession.shared.autocompleteToken,
              let req = request(path: "/api/v1/video/search_autocomplete",
                                query: ["q": t, "alt": "0", "pornstars": "true", "token": token, "orientation": "straight"]) else {
            return await localSuggestions(for: t)
        }
        do {
            let data = try await data(with: req)
            return try JSONDecoder().decode(SearchSuggestions.self, from: data)
        } catch { return await localSuggestions(for: t) }
    }
    
    private func localSuggestions(for q: String) async -> SearchSuggestions {
        var s = SearchSuggestions()
        if let stars = try? await loadStars() {
            s.pornstars = stars.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(10).map {
                SearchSuggestionProfile(slug: $0.path, name: $0.name, rank: nil, id: nil) }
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
            return (it["id"] as? Int ?? 0, n)
        }
        categoriesCache = res
        return res
    }
    
    // MARK: - Trending
    
    func trendingSections() async throws -> [TrendingSection] {
        var secs: [TrendingSection] = []
        if let hot = try? await searchVideos(query: "", filters: SearchFilters(minimumRating: 80), page: 1), !hot.isEmpty {
            secs.append(TrendingSection(title: "Populaire dans votre pays", videos: Array(hot.prefix(20)), kind: .hot))
        }
        if let most = try? await searchVideos(query: "", filters: SearchFilters(sort: .views), page: 1), !most.isEmpty {
            secs.append(TrendingSection(title: "Les plus vus", videos: Array(most.prefix(20)), kind: .mostViewed))
        }
        if let am = try? await searchVideos(query: "", filters: SearchFilters(category: "3", minimumRating: 80), page: 1), !am.isEmpty {
            secs.append(TrendingSection(title: "Top amateurs", videos: Array(am.prefix(20)), kind: .topAmateurs))
        }
        if let tc = try? await searchVideos(query: "", filters: SearchFilters(sort: .rating), page: 1), !tc.isEmpty {
            secs.append(TrendingSection(title: "Top chaînes", videos: Array(tc.prefix(20)), kind: .topChannels))
        }
        if let rc = try? await searchVideos(query: "", filters: SearchFilters(sort: .newest), page: 1), !rc.isEmpty {
            secs.append(TrendingSection(title: "Récemment à la une", videos: Array(rc.prefix(20)), kind: .recentlyFeatured))
        }
        return secs
    }
    
    // MARK: - Account
    
    private func accountHTML(path: String, page: Int) async throws -> String {
        guard let req = request(path: "/" + path, query: ["page": "\(page)"]) else { throw ModernAPIError.invalidURL }
        let data = try await data(with: req)
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }
    
    func accountVideos(section: AccountSection, username: String, page: Int) async throws -> [Video] {
        let html = try await accountHTML(path: section.path(username: username, page: page), page: page)
        return HtmlParserService.shared.parseVideos(html)
    }
    
    func accountPlaylists(username: String, page: Int) async throws -> [AccountPlaylist] {
        let html = try await accountHTML(path: AccountSection.playlists.path(username: username, page: page), page: page)
        return HtmlParserService.shared.parsePlaylists(html)
    }
    
    func accountSubscriptions(username: String, page: Int) async throws -> [ProfileResult] {
        let html = try await accountHTML(path: AccountSection.subscriptions.path(username: username, page: page), page: page)
        return HtmlParserService.shared.parseSubscriptions(html)
    }
}