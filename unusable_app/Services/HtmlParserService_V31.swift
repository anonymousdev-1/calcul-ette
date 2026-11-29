//
//  HtmlParserService.swift
//  unusable_app
//
//  V28: Native HTML parser - zero dependencies
//  Patterns aligned on the current public markup (validated 2026-11-29).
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
            guard let path = firstGroup(pattern: "href=\"(/pornstar/[^\"]+|/model/[^\"]+)\"", in: text),
                  seen.insert(path).inserted else { continue }
            let rawName = firstGroup(pattern: "class=\"title performerCardName\"[^>]*>([\\s\\S]*?)</div>", in: text)
                ?? firstGroup(pattern: "class=\"pornstarThumb\"[^>]*alt=\"([^\"]*)\"", in: text)
            let name = clean(rawName) ?? (path as NSString).lastPathComponent.replacingOccurrences(of: "-", with: " ").capitalized
            let avatar = firstGroup(pattern: "class=\"pornstarThumb\"[^>]*src=\"([^\"]+)\"", in: text)
                ?? firstGroup(pattern: "data-thumb_url=\"([^\"]+)\"", in: text)
            let videos = clean(firstGroup(pattern: "class=\"videos performerCount\"[^>]*>([\\s\\S]*?)</div>", in: text))
            let views = clean(firstGroup(pattern: "class=\"views performerCount\"[^>]*>([\\s\\S]*?)</div>", in: text))
            results.append(ProfileResult(id: path, name: name, kind: .pornstars,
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
            guard let path = firstGroup(pattern: "href=\"(/channels/[^\"]+)\"", in: text),
                  !path.contains("search?"),
                  seen.insert(path).inserted else { continue }
            let name = clean(firstGroup(pattern: "class=\"usernameLink\"[^>]*>([^<]+)<", in: text))
                ?? (path as NSString).lastPathComponent.replacingOccurrences(of: "-", with: " ").capitalized
            let avatar = firstGroup(pattern: "data-thumb_url=\"([^\"]+)\"", in: text)
                ?? firstGroup(pattern: "<img[^>]+src=\"(https?://[^\"]+)\"", in: text)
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
        case .models: return []
        }
    }

    // MARK: - Account videos

    func parseVideos(_ html: String) -> [Video] {
        let blocks = blockMatches(pattern: "<li[^>]*data-video-vkey=\"([^\"]+)\"[\\s\\S]*?</li>", in: html)
        var results: [Video] = []
        var seen = Set<String>()
        for entry in blocks {
            let key = entry.capture
            guard seen.insert(key).inserted else { continue }
            let text = entry.block
            let thumb = firstGroup(pattern: "class=\"videoThumb[^\"]*\"[^>]*src=\"([^\"]+)\"", in: text)
                ?? firstGroup(pattern: "class=\"videoThumb[^\"]*\"[^>]*data-src=\"([^\"]+)\"", in: text)
            let title = clean(firstGroup(pattern: "class=\"videoThumb[^\"]*\"[^>]*alt=\"([^\"]+)\"", in: text))
            let duration = clean(firstGroup(pattern: "class=\"duration[^\"]*\"[^>]*>[\\s\\S]*?class=\"time\">([^<]+)<", in: text))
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

    // MARK: - Account playlists

    func parsePlaylists(_ html: String) -> [AccountPlaylist] {
        let blocks = matches(pattern: "<div class=\"playlistWrapperUpdated\">[\\s\\S]*?</li>", in: html)
        var results: [AccountPlaylist] = []
        var seen = Set<String>()
        for text in blocks {
            guard let href = firstGroup(pattern: "href=\"([^\"]*playlist[^\"]*)\"", in: text)
                    ?? firstGroup(pattern: "href=\"(/[^\"]+)\"", in: text),
                  seen.insert(href).inserted else { continue }
            let title = clean(firstGroup(pattern: "class=\"playlistThumb\"[^>]*alt=\"([^\"]+)\"", in: text))
                ?? clean(firstGroup(pattern: "class=\"playlistTitle\"[^>]*>([^<]+)<", in: text))
                ?? "Playlist"
            let thumb = firstGroup(pattern: "class=\"playlistThumb\"[^>]*src=\"([^\"]+)\"", in: text)
                ?? firstGroup(pattern: "class=\"playlistThumb\"[^>]*data-src=\"([^\"]+)\"", in: text)
            let countText = clean(firstGroup(pattern: "class=\"videosCount\"[^>]*>([^<]+)<", in: text))
            let count = Int((countText ?? "").filter { $0.isNumber }) ?? 0
            let pkey = firstGroup(pattern: "pkey=([0-9]+)", in: href)
            let id = pkey ?? href
            // V31: the site links a playlist from /view_video.php?...&pkey=N, but the
            // video grid only exists on /playlist/N (verified under VPN: 36 thumbs on
            // /playlist/N versus 0 on /view_video.php?...&pkey=N).
            let detailURL = pkey.map { "https://www.pornhub.com/playlist/\($0)" } ?? absolute(href)
            results.append(AccountPlaylist(id: id, title: title, thumbURL: thumb, videoCount: count,
                                           url: detailURL))
        }
        return results
    }

    // MARK: - Playlist detail (validated markup 2026-11-29)

    func parsePlaylistVideos(_ html: String) -> [Video] {
        let blocks = matches(pattern: "<li class=\"playlistRedesign__video\">[\\s\\S]*?</li>", in: html)
        var results: [Video] = []
        var seen = Set<String>()
        for text in blocks {
            guard let href = firstGroup(pattern: "href=\"([^\"]*view_video\\.php\\?viewkey=[^\"]+)\"", in: text),
                  let key = firstGroup(pattern: "viewkey=([^&\"\\s]+)", in: href),
                  seen.insert(key).inserted else { continue }
            let title = clean(firstGroup(pattern: "class=\"playlistRedesign__video__title\">([^<]+)<", in: text))
            let thumb = firstGroup(pattern: "class=\"js-playlistVideoThumb\"[^>]*src=\"([^\"]+)\"", in: text)
            results.append(Video(video_id: key,
                                 title: title,
                                 duration: nil,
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
                                 url: absolute(href),
                                 segment: "straight"))
        }
        return results
    }

    // MARK: - Account subscriptions

    func parseSubscriptions(_ html: String) -> [ProfileResult] {
        let tags = matches(pattern: "<a[^>]*class=\"userLink[^\"]*\"[^>]*>", in: html)
        var results: [ProfileResult] = []
        var seen = Set<String>()
        for tag in tags {
            guard let path = firstGroup(pattern: "href=\"([^\"]+)\"", in: tag),
                  seen.insert(path).inserted else { continue }
            let slug = (path as NSString).lastPathComponent
            let name = slug.replacingOccurrences(of: "-", with: " ").capitalized
            let avatar = firstGroup(pattern: "data-thumb_url=\"([^\"]+)\"", in: tag)
            results.append(ProfileResult(id: path, name: name, kind: .channels,
                                         avatarURL: avatar, videoCountText: nil, viewsText: nil,
                                         path: absolute(path)))
        }
        return results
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
            let capture = m.numberOfRanges > 1 ? ns.substring(with: m.range(at: 1)) : ""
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
