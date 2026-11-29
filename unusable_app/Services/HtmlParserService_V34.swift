//
//  HtmlParserService_V34.swift
//  unusable_app
//
//  V34: Native HTML parser - zero dependencies
//  Upgrades over V33:
//    - parseSubscriptions now parses `bigThumbWrapper` cards (with real avatar + display name
//      + accurate ProfileKind), plus `parsePornstars` and `parseChannels` for `/pornstar_subscriptions`
//      and `/channel_subscriptions`, excluding the logged-in user's own profile link.
//    - parseProfilePageVideos extracts real creator videos + views/ratings from profile/channel pages.
//    - extractProfileHeaderInfo extracts avatar & subscriber count from profile HTML.
//

import Foundation

final class HtmlParserService {
    static let shared = HtmlParserService()
    private init() {}

    // MARK: - Profiles

    func parsePornstars(_ html: String) -> [ProfileResult] {
        let blocks = matches(pattern: "<div class=\"pornstarWrap performerCard\">[\\s\\S]*?</li>", in: html)
        var results: [ProfileResult] = []
        var seen = Set<String>()
        for block in blocks {
            let text = block
            guard let rawPath = firstGroup(pattern: "href=\"(/pornstar/[^\"]+|/model/[^\"]+)\"", in: text),
                  let path = cleanURL(rawPath),
                  seen.insert(path).inserted else { continue }
            let rawName = firstGroup(pattern: "class=\"title performerCardName\"[^>]*>([\\s\\S]*?)</div>", in: text)
                ?? firstGroup(pattern: "class=\"pornstarThumb\"[^>]*alt=\"([^\"]*)\"", in: text)
            let name = clean(rawName) ?? (path as NSString).lastPathComponent.replacingOccurrences(of: "-", with: " ").capitalized
            let avatar = cleanURL(
                firstGroup(pattern: "class=\"pornstarThumb\"[^>]*src=\"([^\"]+)\"", in: text)
                ?? firstGroup(pattern: "data-thumb_url=\"([^\"]+)\"", in: text)
            )
            let videos = clean(firstGroup(pattern: "class=\"videos performerCount\"[^>]*>([\\s\\S]*?)</div>", in: text))
            let views = clean(firstGroup(pattern: "class=\"views performerCount\"[^>]*>([\\s\\S]*?)</div>", in: text))
            let kind: ProfileKind = path.lowercased().hasPrefix("/model/") ? .models : .pornstars
            results.append(ProfileResult(id: path, name: name, kind: kind,
                                         avatarURL: avatar, videoCountText: videos, viewsText: views,
                                         path: absolute(path)))
        }
        return results
    }

    func parseChannels(_ html: String) -> [ProfileResult] {
        let blocks = matches(pattern: "<div class=\"positionRelative channelsListWrapper clearfix\">[\\s\\S]*?</li>", in: html)
        var results: [ProfileResult] = []
        var seen = Set<String>()
        for text in blocks {
            guard let rawPath = firstGroup(pattern: "href=\"(/channels/[^\"]+)\"", in: text),
                  let path = cleanURL(rawPath),
                  !path.contains("search?"),
                  seen.insert(path).inserted else { continue }
            let name = clean(firstGroup(pattern: "class=\"usernameLink\"[^>]*>([^<]+)<", in: text))
                ?? (path as NSString).lastPathComponent.replacingOccurrences(of: "-", with: " ").capitalized
            let avatar = cleanURL(
                firstGroup(pattern: "data-thumb_url=\"([^\"]+)\"", in: text)
                ?? firstGroup(pattern: "<img[^>]+src=\"(https?://[^\"]+)\"", in: text)
            )
            let videos = clean(firstGroup(pattern: "Videos<span>([^<]+)</span>", in: text))
            let views = clean(firstGroup(pattern: "Video Views<span>([^<]+)</span>", in: text))
            results.append(ProfileResult(id: path, name: name, kind: .channels,
                                         avatarURL: avatar, videoCountText: videos, viewsText: views,
                                         path: absolute(path)))
        }
        return results
    }

    func parseProfiles(_ html: String, kind: ProfileKind) -> [ProfileResult] {
        switch kind {
        case .pornstars: return parsePornstars(html)
        case .channels: return parseChannels(html)
        case .models: return parsePornstars(html)
        }
    }

    // MARK: - Videos (Account / Profile / Watch grids)

    func parseVideos(_ html: String) -> [Video] {
        let blocks = blockMatches(pattern: "<li[^>]*data-video-vkey=\"([^\"]+)\"[\\s\\S]*?</li>", in: html)
        var results: [Video] = []
        var seen = Set<String>()
        for entry in blocks {
            let key = entry.capture.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            let text = entry.block
            let thumb = cleanURL(
                firstGroup(pattern: "class=\"[^\"]*videoThumb[^\"]*\"[^>]*src=\"([^\"]+)\"", in: text)
                ?? firstGroup(pattern: "class=\"[^\"]*videoThumb[^\"]*\"[^>]*data-src=\"([^\"]+)\"", in: text)
                ?? firstGroup(pattern: "data-thumb_url=\"(https://[^\"]+)\"", in: text)
                ?? firstGroup(pattern: "<img[^>]+src=\"(https://[^\"]+\\.(?:jpg|jpeg|png|webp)[^\"]*)\"", in: text)
            )
            let title = clean(firstGroup(pattern: "class=\"[^\"]*videoThumb[^\"]*\"[^>]*alt=\"([^\"]+)\"", in: text))
                ?? clean(firstGroup(pattern: "class=\"[^\"]*title[^\"]*\"[^>]*>[\\s\\S]*?<a[^>]*>([\\s\\S]*?)</a>", in: text))
                ?? clean(firstGroup(pattern: "alt=\"([^\"]+)\"", in: text))
            let duration = clean(firstGroup(pattern: "class=\"duration[^\"]*\"[^>]*>[\\s\\S]*?class=\"time\">([^<]+)<", in: text))
                ?? clean(firstGroup(pattern: "class=\"[^\"]*(?:duration|time)[^\"]*\"[^>]*>([^<]+)<", in: text))
            let views = parseCompactCount(firstGroup(pattern: "class=\"views\"[^>]*>[\\s\\S]*?<var>([^<]+)</var>", in: text)
                ?? firstGroup(pattern: "class=\"views\"[^>]*>([^<]+)<", in: text))
            let ratingText = firstGroup(pattern: "class=\"rating-container[^\"]*\"[\\s\\S]*?<div class=\"value\">\\s*([0-9]+)%?", in: text)
            let rating = ratingText.flatMap { Double($0) }

            results.append(Video(video_id: key,
                                 title: title,
                                 duration: duration,
                                 views: views,
                                 rating: rating,
                                 ratings: nil,
                                 publish_date: nil,
                                 thumb: thumb,
                                 default_thumb: thumb,
                                 thumbs: nil,
                                 tags: nil,
                                 pornstars: nil,
                                 categories: nil,
                                 url: "https://www.pornhub.com/view_video.php?viewkey=\(key)",
                                 segment: "straight"))
        }
        return results
    }

    func parseProfilePageVideos(_ html: String) -> [Video] {
        let primary = parseVideos(html)
        if !primary.isEmpty { return primary }
        return parseSearchVideosHTML(html)
    }

    // MARK: - Account playlists

    func parsePlaylists(_ html: String) -> [AccountPlaylist] {
        let patterns = [
            "<div class=\"playlistWrapperUpdated\">[\\s\\S]*?</li>",
            "<li[^>]*id=\"playlist_[^\"]*\"[^>]*>[\\s\\S]*?</li>",
            "<div[^>]*class=\"[^\"]*playlistWrapper[^\"]*\"[^>]*>[\\s\\S]*?</div>\\s*</div>"
        ]
        let blocks = patterns.flatMap { matches(pattern: $0, in: html) }
        var results: [AccountPlaylist] = []
        var seen = Set<String>()

        for text in blocks {
            let rawLinks = blockMatches(pattern: "href=\"([^\"]+)\"", in: text)
                .compactMap { cleanURL($0.capture) }
                .filter { link in
                    let lower = link.lowercased()
                    return !lower.isEmpty && !lower.hasPrefix("javascript:") && lower != "#"
                }

            let directLink = rawLinks.first { link in
                guard let slug = firstGroup(pattern: "/playlist/([A-Za-z0-9_-]+)", in: link) else { return false }
                let lower = slug.lowercased()
                return lower != "viewchunked" && lower != "create"
            }
            let pkeyLink = rawLinks.first { link in
                firstGroup(pattern: "[?&]pkey=([A-Za-z0-9_-]+)", in: link) != nil
            }

            guard let chosen = directLink ?? pkeyLink else { continue }
            let extractedKey = firstGroup(pattern: "/playlist/([A-Za-z0-9_-]+)", in: chosen)
                ?? firstGroup(pattern: "[?&]pkey=([A-Za-z0-9_-]+)", in: chosen)
            guard let playlistKey = extractedKey, !playlistKey.isEmpty else { continue }
            guard seen.insert(playlistKey).inserted else { continue }

            let title = clean(firstGroup(pattern: "data-label=\"playlist_title\"[^>]*>([\\s\\S]*?)</a>", in: text))
                ?? clean(firstGroup(pattern: "class=\"playlistThumb\"[^>]*alt=\"([^\"]+)\"", in: text))
                ?? clean(firstGroup(pattern: "class=\"[^\"]*playlistTitle[^\"]*\"[^>]*>([\\s\\S]*?)<", in: text))
                ?? clean(firstGroup(pattern: "alt=\"([^\"]+)\"", in: text))
                ?? (playlistKey.lowercased() == "watchlater" ? "À regarder plus tard" : "Playlist")

            let thumb = cleanURL(
                firstGroup(pattern: "class=\"playlistThumb\"[^>]*src=\"([^\"]+)\"", in: text)
                ?? firstGroup(pattern: "class=\"playlistThumb\"[^>]*data-src=\"([^\"]+)\"", in: text)
                ?? firstGroup(pattern: "<img[^>]+src=\"(https://[^\"]+\\.(?:jpg|jpeg|png|webp)[^\"]*)\"", in: text)
                ?? firstGroup(pattern: "<img[^>]+data-src=\"(https://[^\"]+\\.(?:jpg|jpeg|png|webp)[^\"]*)\"", in: text)
            )

            let countText = clean(firstGroup(pattern: "class=\"thumbCountUpdated\"[\\s\\S]*?<span>\\s*([0-9][0-9.,]*)\\s*</span>", in: text))
                ?? clean(firstGroup(pattern: "class=\"videosCount\"[^>]*>([^<]+)<", in: text))
                ?? clean(firstGroup(pattern: "class=\"[^\"]*videos[^\"]*\"[^>]*>\\s*([0-9]+)", in: text))
            let count = Int((countText ?? "").filter { $0.isNumber }) ?? 0

            var detailURL = "https://www.pornhub.com/playlist/\(playlistKey)"
            if let pLink = pkeyLink,
               let firstVKey = firstGroup(pattern: "viewkey=([^&\"#\\s]+)", in: pLink) {
                detailURL += "#vkey=\(firstVKey)"
            }
            results.append(AccountPlaylist(id: playlistKey,
                                           title: title,
                                           thumbURL: thumb,
                                           videoCount: count,
                                           url: detailURL))
        }
        return results
    }

    // MARK: - Playlist detail

    func parsePlaylistVideos(_ html: String) -> [Video] {
        let patterns = [
            "<li[^>]*class=\"[^\"]*playlistRedesign__video[^\"]*\"[^>]*>[\\s\\S]*?</li>",
            "<li[^>]*class=\"[^\"]*playlist-item[^\"]*\"[^>]*>[\\s\\S]*?</li>"
        ]
        let blocks = patterns.flatMap { matches(pattern: $0, in: html) }
        var results: [Video] = []
        var seen = Set<String>()

        for text in blocks {
            guard let rawHref = firstGroup(pattern: "href=\"([^\"]*view_video\\.php\\?viewkey=[^\"]+)\"", in: text)
                    ?? firstGroup(pattern: "href=\"([^\"]*viewkey=[^\"]+)\"", in: text),
                  let href = cleanURL(rawHref),
                  let key = firstGroup(pattern: "viewkey=([^&\"#\\s]+)", in: href),
                  seen.insert(key).inserted else { continue }
            let title = clean(firstGroup(pattern: "class=\"[^\"]*playlistRedesign__video__title[^\"]*\"[^>]*>([\\s\\S]*?)<", in: text))
                ?? clean(firstGroup(pattern: "alt=\"([^\"]+)\"", in: text))
                ?? clean(firstGroup(pattern: "title=\"([^\"]+)\"", in: text))
            let thumb = cleanURL(
                firstGroup(pattern: "class=\"js-playlistVideoThumb\"[^>]*src=\"([^\"]+)\"", in: text)
                ?? firstGroup(pattern: "class=\"js-playlistVideoThumb\"[^>]*data-src=\"([^\"]+)\"", in: text)
                ?? firstGroup(pattern: "<img[^>]+src=\"(https://[^\"]+\\.(?:jpg|jpeg|png|webp)[^\"]*)\"", in: text)
                ?? firstGroup(pattern: "<img[^>]+data-src=\"(https://[^\"]+\\.(?:jpg|jpeg|png|webp)[^\"]*)\"", in: text)
            )
            let duration = clean(firstGroup(pattern: "class=\"[^\"]*(?:duration|time)[^\"]*\"[^>]*>([^<]+)<", in: text))
            results.append(Video(video_id: key,
                                 title: title,
                                 duration: duration,
                                 views: nil,
                                 rating: nil,
                                 ratings: nil,
                                 publish_date: nil,
                                 thumb: thumb,
                                 default_thumb: thumb,
                                 thumbs: nil,
                                 tags: nil,
                                 pornstars: nil,
                                 categories: nil,
                                 url: "https://www.pornhub.com/view_video.php?viewkey=\(key)",
                                 segment: "straight"))
        }
        return results
    }

    // MARK: - Search HTML fallback

    func parseSearchVideosHTML(_ html: String) -> [Video] {
        let blocks = matches(pattern: "<li[^>]*class=\"[^\"]*(videoSearchList|videoThumbnailOuter|videoItem|thumbnailContainer)[^\"]*\"[^>]*>[\\s\\S]*?</li>", in: html)
        var results: [Video] = []
        var seen = Set<String>()
        for text in blocks {
            guard let rawHref = firstGroup(pattern: "href=\"([^\"]*view_video\\.php\\?viewkey=[^\"]+)\"", in: text),
                  let href = cleanURL(rawHref),
                  let key = firstGroup(pattern: "viewkey=([^&\"#\\s]+)", in: href),
                  seen.insert(key).inserted else { continue }
            let title = clean(firstGroup(pattern: "class=\"[^\"]*videoTitle[^\"]*\"[^>]*>([\\s\\S]*?)<", in: text))
                ?? clean(firstGroup(pattern: "alt=\"([^\"]+)\"", in: text))
            let thumb = cleanURL(
                firstGroup(pattern: "class=\"[^\"]*videoThumb[^\"]*\"[^>]*src=\"([^\"]+)\"", in: text)
                ?? firstGroup(pattern: "class=\"[^\"]*videoThumb[^\"]*\"[^>]*data-src=\"([^\"]+)\"", in: text)
                ?? firstGroup(pattern: "<img[^>]+src=\"(https://[^\"]+\\.(?:jpg|jpeg|png|webp)[^\"]*)\"", in: text)
                ?? firstGroup(pattern: "<img[^>]+data-src=\"(https://[^\"]+\\.(?:jpg|jpeg|png|webp)[^\"]*)\"", in: text)
            )
            let duration = clean(firstGroup(pattern: "class=\"[^\"]*time[^\"]*\"[^>]*>([^<]+)<", in: text))
            results.append(Video(video_id: key, title: title, duration: duration, views: nil,
                                 rating: nil, ratings: nil, publish_date: nil, thumb: thumb,
                                 default_thumb: thumb, thumbs: nil, tags: nil, pornstars: nil,
                                 categories: nil, url: "https://www.pornhub.com/view_video.php?viewkey=\(key)",
                                 segment: "straight"))
        }
        return results
    }

    // MARK: - V34: Subscriptions (Members/Models + Pornstars + Channels with real avatars)

    func parseSubscriptions(_ html: String, excludingUsername: String = "") -> [ProfileResult] {
        var results: [ProfileResult] = []
        var seen = Set<String>()
        let excludedLower = excludingUsername.lowercased()
        let reserved: Set<String> = ["discover", "search", "login", "signup", "model_signup", "create_account_select"]

        // 1. Pornstar cards (on `/users/{u}/pornstar_subscriptions`)
        for star in parsePornstars(html) {
            let key = star.path.lowercased()
            if seen.insert(key).inserted {
                results.append(star)
            }
        }

        // 2. Channel cards (on `/users/{u}/channel_subscriptions`)
        for channel in parseChannels(html) {
            let key = channel.path.lowercased()
            if seen.insert(key).inserted {
                results.append(channel)
            }
        }

        // 3. Member/Model/Channel `bigThumbWrapper` & `subscriptionsWrapper` items
        let wrapperBlocks = matches(pattern: "<div class=\"bigThumbWrapper\">[\\s\\S]*?</div>", in: html)
            + matches(pattern: "<li[^>]*class=\"[^\"]*userWidget[^\"]*\"[^>]*>[\\s\\S]*?</li>", in: html)

        for block in wrapperBlocks {
            guard let rawPath = firstGroup(pattern: "href=\"(/(?:user|users|model|pornstar|channels?)/[A-Za-z0-9_.-]+)\"", in: block),
                  let path = cleanURL(rawPath),
                  let slug = firstGroup(pattern: "/(?:user|users|model|pornstar|channels?)/([A-Za-z0-9_.-]+)", in: path) else {
                continue
            }
            let slugLower = slug.lowercased()
            guard !reserved.contains(slugLower), slugLower != excludedLower else { continue }

            let fullPath = absolute(path)
            guard seen.insert(fullPath.lowercased()).inserted else { continue }

            let kind = Self.kindForPath(path)
            let rawTitle = firstGroup(pattern: "title=\"([^\"]+)\"", in: block)
                ?? firstGroup(pattern: "alt=\"([^\"]+)\"", in: block)
            let cleanedTitle = clean(rawTitle)
            let name: String
            if let t = cleanedTitle, !t.lowercased().contains("avatar") {
                name = t
            } else {
                name = slug.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").capitalized
            }

            let avatar = cleanURL(
                firstGroup(pattern: "<img[^>]+src=\"(https?://[^\"]+)\"", in: block)
                ?? firstGroup(pattern: "data-thumb_url=\"(https?://[^\"]+)\"", in: block)
                ?? firstGroup(pattern: "data-src=\"(https?://[^\"]+)\"", in: block)
            )

            results.append(ProfileResult(
                id: path,
                name: name,
                kind: kind,
                avatarURL: avatar,
                videoCountText: nil,
                viewsText: nil,
                path: fullPath
            ))
        }

        return results
    }

    // MARK: - Profile Header Info (Avatar & Subscribers)

    func extractProfileHeaderInfo(from html: String) -> (avatarURL: String?, subscribersText: String?) {
        let avatar = cleanURL(
            firstGroup(pattern: "id=\"getAvatar\"[^>]*src=\"(https?://[^\"]+)\"", in: html)
            ?? firstGroup(pattern: "id=\"coverPictureDefault\"[^>]*src=\"(https?://[^\"]+)\"", in: html)
            ?? firstGroup(pattern: "property=\"og:image\"\\s+content=\"(https?://[^\"]+)\"", in: html)
        )
        let subs = clean(
            firstGroup(pattern: "data-title=\"Abonnés\"[^>]*>([\\s\\S]*?)</span>", in: html)
            ?? firstGroup(pattern: "Subscribers:\\s*<span[^>]*>([^<]+)<", in: html)
        )
        return (avatar, subs)
    }

    static func kindForPath(_ path: String) -> ProfileKind {
        let lower = path.lowercased()
        if lower.contains("/channel") { return .channels }
        if lower.contains("/pornstar/") { return .pornstars }
        return .models
    }

    // MARK: - Helpers

    private struct Block {
        let block: String
        let capture: String
    }

    private func matches(pattern: String, in html: String) -> [String] {
        blockMatches(pattern: pattern, in: html).map { $0.block }
    }

    private func blockMatches(pattern: String, in html: String) -> [Block] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let ns = html as NSString
        return regex.matches(in: html, range: NSRange(location: 0, length: ns.length)).map { m in
            let block = ns.substring(with: m.range)
            let capture = (m.numberOfRanges > 1 && m.range(at: 1).location != NSNotFound)
                ? ns.substring(with: m.range(at: 1))
                : ""
            return Block(block: block, capture: capture)
        }
    }

    private func firstGroup(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return nil }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private func parseCompactCount(_ raw: String?) -> Int? {
        guard let text = clean(raw)?.uppercased(), !text.isEmpty else { return nil }
        let numString = text.filter { $0.isNumber || $0 == "." || $0 == "," }.replacingOccurrences(of: ",", with: ".")
        guard let base = Double(numString) else { return nil }
        if text.contains("M") { return Int(base * 1_000_000) }
        if text.contains("K") { return Int(base * 1_000) }
        return Int(base)
    }

    private func cleanURL(_ raw: String?) -> String? {
        guard let raw = raw else { return nil }
        var s = raw
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("href=\"") { s = String(s.dropFirst(6)) }
        if s.hasSuffix("\"") { s = String(s.dropLast()) }
        if s.hasPrefix("data:image") { return nil }
        return s.isEmpty ? nil : s
    }

    private func clean(_ raw: String?) -> String? {
        guard let raw = raw else { return nil }
        let noTags = raw.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let decoded = noTags
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    private func absolute(_ path: String) -> String {
        if path.hasPrefix("http") { return path }
        return "https://www.pornhub.com" + (path.hasPrefix("/") ? path : "/" + path)
    }
}
