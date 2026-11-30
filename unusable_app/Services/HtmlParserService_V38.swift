//
//  HtmlParserService_V35.swift
//  unusable_app
//
//  V35: Native HTML parsing engine — fixes logged-in Subscriptions parsing across all
//  Pornhub sub-tabs (`bigThumbList` with `#profileBlockReport`/`camShowOn`,
//  `channelSubChannelWig`, `pornstarWrap`/`performerCard` with nested `performerNameInfo`,
//  `boxUserSlim`, and `/subscriptions` feed fallback) AND upgrades mobile video card
//  parsing (`480x270` 16:9 posters, `<span class="time">` durations, `<div class="views">`).
//

import Foundation

final class HtmlParserService {
    static let shared = HtmlParserService()
    private var base: String { AccountSession.shared.activeBaseURL }

    private init() {}

    // MARK: - Videos (Favorites, History, Playlists, Search HTML, Home 480x270, Profile Videos)

    func parseVideos(_ html: String) -> [Video] {
        var results: [Video] = []
        var seen = Set<String>()

        // Use card-start slicing on `<li ... data-video-vkey="...">` so nested menus never truncate a card
        let slices = cardSlices(
            startingWith: "<li\\b[^>]*data-video-vkey=\"([a-zA-Z0-9]+)\"[^>]*>",
            maxLength: 5500,
            in: html
        )

        for slice in slices {
            guard let vkey = capture("data-video-vkey=\"([a-zA-Z0-9]+)\"", in: slice),
                  !vkey.isEmpty,
                  seen.insert(vkey).inserted else { continue }

            if let seg = capture("data-video-segment=\"([^\"]+)\"", in: slice)?.lowercased(),
               seg != "straight" {
                continue
            }

            let title = clean(
                capture("<div[^>]*class=\"[^\"]*\\btitle\\b[^\"]*\"[^>]*>[\\s\\S]*?<a[^>]*>([\\s\\S]*?)</a>", in: slice)
                ?? capture("<span[^>]*class=\"[^\"]*\\btitle\\b[^\"]*\"[^>]*>[\\s\\S]*?<a[^>]*title=\"([^\"]+)\"", in: slice)
                ?? capture("<a[^>]*href=\"/view_video\\.php\\?viewkey=[^\"]+\"[^>]*title=\"([^\"]+)\"", in: slice)
                ?? capture("<img[^>]*class=\"[^\"]*videoThumb[^\"]*\"[^>]*alt=\"([^\"]+)\"", in: slice)
                ?? capture("<img[^>]*alt=\"([^\"]+)\"", in: slice)
            )
            if isBannedText(title) { continue }

            // Prioritize crisp 480x270 16:9 `data-poster` / `data-path` / `data-mediumthumb` / `src`
            let thumb = bestThumbURL(in: slice)

            // Support BOTH mobile `<div class="duration..."><span class="time">17:03</span></div>` AND desktop `<var class="duration">`
            let duration = clean(
                capture("<div[^>]*class=\"[^\"]*duration[^\"]*\"[^>]*>[\\s\\S]{0,240}?<span[^>]*class=\"[^\"]*time[^\"]*\"[^>]*>([^<]+)</span>", in: slice)
                ?? capture("<var[^>]*class=\"[^\"]*duration[^\"]*\"[^>]*>([^<]+)</var>", in: slice)
                ?? capture("<span[^>]*class=\"[^\"]*time[^\"]*\"[^>]*>([0-9]{1,2}:[0-9]{2}(?::[0-9]{2})?)</span>", in: slice)
                ?? capture("class=\"duration\">([^<]+)<", in: slice)
            )

            // Support BOTH mobile `<div class="views">251K Vues</div>` AND desktop `<span class="views"><var>...</var>`
            let viewsRaw = capture("<div[^>]*class=\"[^\"]*\\bviews\\b[^\"]*\"[^>]*>([\\s\\S]*?)</div>", in: slice)
                ?? capture("<span[^>]*class=\"[^\"]*\\bviews\\b[^\"]*\"[^>]*>\\s*<var>([^<]+)</var>", in: slice)
                ?? capture("<var>([0-9.,KMBkmb\\s]+)</var>\\s*(?:views|vues)", in: slice)
            let views = parseViews(viewsRaw)

            let ratingRaw = capture("<div[^>]*class=\"[^\"]*value[^\"]*\"[^>]*>\\s*([0-9]+)%\\s*</div>", in: slice)
                ?? capture("class=\"rating-container[^\"]*\"[\\s\\S]{0,220}?([0-9]+)%", in: slice)
            let rating = ratingRaw.flatMap { Double($0) }

            let uploaderName = clean(
                capture("<a[^>]*class=\"[^\"]*uploaderLink[^\"]*\"[^>]*>([\\s\\S]*?)</a>", in: slice)
                ?? capture("<span[^>]*class=\"[^\"]*usernameBadgesWrapper[^\"]*\"[^>]*>[\\s\\S]{0,240}?<a[^>]*>([\\s\\S]*?)</a>", in: slice)
            )
            let stars: [Pornstar]? = {
                guard let u = uploaderName, !u.isEmpty, !isBannedText(u) else { return nil }
                return [Pornstar(pornstar_name: u)]
            }()

            let thumbItems: [Thumb]? = thumb.map { [Thumb(size: "480x270", width: "480", height: "270", src: $0)] }

            results.append(Video(
                video_id: vkey,
                title: title ?? "Vidéo",
                duration: duration,
                views: views,
                rating: rating,
                ratings: nil,
                publish_date: nil,
                thumb: thumb,
                default_thumb: thumb,
                thumbs: thumbItems,
                tags: nil,
                pornstars: stars,
                categories: nil,
                url: "\(base)/view_video.php?viewkey=\(vkey)",
                segment: "straight"
            ))
        }
        return results
    }

    func parseSearchVideosHTML(_ html: String) -> [Video] {
        let direct = parseVideos(html)
        if !direct.isEmpty { return direct }

        let blocks = matches("<li[^>]*class=\"[^\"]*(?:videoSearchList|videoThumbnailOuter|videoItem|thumbnailContainer)[^\"]*\"[^>]*>[\\s\\S]*?</li>", in: html)
        var results: [Video] = []
        var seen = Set<String>()
        for text in blocks {
            guard let rawHref = capture("href=\"([^\"]*view_video\\.php\\?viewkey=[^\"]+)\"", in: text),
                  let key = capture("viewkey=([^&\"#\\s]+)", in: decodeEntities(rawHref)),
                  !key.isEmpty,
                  seen.insert(key).inserted else { continue }
            let title = clean(
                capture("class=\"[^\"]*videoTitle[^\"]*\"[^>]*>([\\s\\S]*?)<", in: text)
                ?? capture("alt=\"([^\"]+)\"", in: text)
            )
            if isBannedText(title) { continue }
            let thumb = bestThumbURL(in: text)
            let duration = clean(capture("class=\"[^\"]*(?:duration|time)[^\"]*\"[^>]*>([^<]+)<", in: text))
            results.append(Video(
                video_id: key,
                title: title ?? "Vidéo",
                duration: duration,
                views: nil,
                rating: nil,
                ratings: nil,
                publish_date: nil,
                thumb: thumb,
                default_thumb: thumb,
                thumbs: thumb.map { [Thumb(size: "480x270", width: "480", height: "270", src: $0)] },
                tags: nil,
                pornstars: nil,
                categories: nil,
                url: "\(base)/view_video.php?viewkey=\(key)",
                segment: "straight"
            ))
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

    /// Parses ALL creator uploaded/featured videos on `/pornstar/.../videos`, `/model/.../videos`, `/channels/.../videos`, and `/users/.../videos`.
    /// Uses tag-depth-balanced container extraction so nested `<div>` wrappers inside `<li data-video-vkey="...">` cards
    /// NEVER truncate `<ul id="mostRecentVideosSection">` after the first video card.
    func parseProfilePageVideos(_ html: String) -> [Video] {
        let idPattern = "<(ul|div|section)\\b[^>]*\\bid=\"(?:uploadedVideosSection|mostRecentVideosSection|claimedMostRecentVideosSection|pornstarsVideoSection|profileVideos|showAllChanelVideos|videoLists|modelMostRecentVideosSection|publicVideosSection)\"[^>]*>"
        var scopedSections = extractBalancedElements(openingPattern: idPattern, in: html)

        if scopedSections.isEmpty {
            let classPattern = "<(ul|div)\\b[^>]*\\bclass=\"[^\"]*(?:modelShorties__recent__videos|pornstarsVideos|videos\\s+row-5-thumbs|channelVideos)[^\"]*\"[^>]*>"
            scopedSections = extractBalancedElements(openingPattern: classPattern, in: html)
        }

        if !scopedSections.isEmpty {
            var scoped: [Video] = []
            var seen = Set<String>()
            for section in scopedSections {
                for v in parseVideos(section) where seen.insert(v.videoID).inserted {
                    scoped.append(v)
                }
            }
            if scoped.count >= 2 {
                return scoped
            }
            let fullFallback = parseVideos(html)
            if fullFallback.count > scoped.count {
                return fullFallback
            }
            if !scoped.isEmpty {
                return scoped
            }
        }
        return parseVideos(html)
    }

    /// Extracts complete HTML elements whose opening tag matches `openingPattern` (group 1 = tag name),
    /// balancing nested `<tagName ...>` and `</tagName>` occurrences so inner child tags never truncate early.
    private func extractBalancedElements(openingPattern: String, in html: String) -> [String] {
        guard let openRx = try? NSRegularExpression(pattern: openingPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        let ns = html as NSString
        let totalLen = ns.length
        let openMatches = openRx.matches(in: html, range: NSRange(location: 0, length: totalLen))
        guard !openMatches.isEmpty else { return [] }

        var results: [String] = []
        results.reserveCapacity(openMatches.count)

        for m in openMatches {
            guard m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound else { continue }
            let tagName = ns.substring(with: m.range(at: 1)).lowercased()
            let startLoc = m.range.location
            let afterOpenLoc = m.range.location + m.range.length
            guard afterOpenLoc <= totalLen else { continue }

            let tokenPattern = "<(/?)\(NSRegularExpression.escapedPattern(for: tagName))\\b[^>]*>"
            guard let tokenRx = try? NSRegularExpression(pattern: tokenPattern, options: [.caseInsensitive]) else { continue }

            var depth = 1
            var endLoc = totalLen
            tokenRx.enumerateMatches(in: html, options: [], range: NSRange(location: afterOpenLoc, length: totalLen - afterOpenLoc)) { tok, _, stop in
                guard let tok = tok else { return }
                let isClosing = tok.range(at: 1).length > 0
                let fullToken = ns.substring(with: tok.range)
                let isSelfClosing = !isClosing && fullToken.hasSuffix("/>")
                if isClosing {
                    depth -= 1
                    if depth == 0 {
                        endLoc = tok.range.location + tok.range.length
                        stop.pointee = true
                    }
                } else if !isSelfClosing {
                    depth += 1
                }
            }

            if endLoc > startLoc {
                results.append(ns.substring(with: NSRange(location: startLoc, length: endLoc - startLoc)))
            }
        }
        return results
    }

    // MARK: - Playlists (Owner + Public + Watch Later) & Playlist Detail

    func parsePlaylists(_ html: String) -> [AccountPlaylist] {
        let patterns = [
            "<div class=\"playlistWrapperUpdated\">[\\s\\S]*?</li>",
            "<li[^>]*(?:id=\"playlist_[^\"]+\"|data-playlist-id=\"[^\"]+\"|class=\"[^\"]*playlist_[^\"]*\")[^>]*>[\\s\\S]*?</li>",
            "<div[^>]*class=\"[^\"]*playlistWrapper[^\"]*\"[^>]*>[\\s\\S]*?</div>\\s*</div>"
        ]
        let blocks = patterns.flatMap { matches($0, in: html) }
        var results: [AccountPlaylist] = []
        var seen = Set<String>()

        for text in blocks {
            let rawHrefs = matches("href=\"([^\"]+)\"", in: text)
                .compactMap { capture("href=\"([^\"]+)\"", in: $0) }
                .map { decodeEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { link in
                    let lower = link.lowercased()
                    return !lower.isEmpty && !lower.hasPrefix("javascript:") && lower != "#"
                }

            let directLink = rawHrefs.first { link in
                guard let slug = capture("/playlist/([A-Za-z0-9_-]+)", in: link) else { return false }
                let lower = slug.lowercased()
                return lower != "viewchunked" && lower != "create"
            }
            let pkeyLink = rawHrefs.first { link in
                capture("[?&]pkey=([A-Za-z0-9_-]+)", in: link) != nil
            }

            let extractedKey = directLink.flatMap { capture("/playlist/([A-Za-z0-9_-]+)", in: $0) }
                ?? pkeyLink.flatMap { capture("[?&]pkey=([A-Za-z0-9_-]+)", in: $0) }
                ?? capture("data-playlist-id=\"([A-Za-z0-9_-]+)\"", in: text)
                ?? capture("id=\"playlist_([A-Za-z0-9_-]+)\"", in: text)

            guard let playlistKey = extractedKey, !playlistKey.isEmpty, seen.insert(playlistKey).inserted else { continue }

            let title = clean(
                capture("data-label=\"playlist_title\"[^>]*>([\\s\\S]*?)</a>", in: text)
                ?? capture("class=\"playlistThumb\"[^>]*alt=\"([^\"]+)\"", in: text)
                ?? capture("class=\"[^\"]*playlistTitle[^\"]*\"[^>]*>([\\s\\S]*?)<", in: text)
                ?? capture("<a[^>]*href=\"/playlist/[^\"]+\"[^>]*title=\"([^\"]+)\"", in: text)
                ?? capture("class=\"[^\"]*title[^\"]*\"[^>]*>[\\s\\S]*?<a[^>]*href=\"/playlist/[^\"]+\"[^>]*>([\\s\\S]*?)</a>", in: text)
                ?? capture("alt=\"([^\"]+)\"", in: text)
            ) ?? (playlistKey.lowercased() == "watchlater" ? "À regarder plus tard" : "Playlist #\(playlistKey)")

            let thumb = bestThumbURL(in: text)

            let countText = clean(
                capture("class=\"thumbCountUpdated\"[\\s\\S]*?<span>\\s*([0-9][0-9.,]*)\\s*</span>", in: text)
                ?? capture("class=\"videosCount\"[^>]*>([^<]+)<", in: text)
                ?? capture("class=\"playlistVideosCount[^\"]*\"[^>]*>\\s*([0-9]+)", in: text)
                ?? capture("<var>([0-9]+)</var>\\s*(?:vid|video)", in: text)
                ?? capture("([0-9]+)\\s*(?:vidéos|videos|vidéo|video)", in: text)
            )
            let count = Int((countText ?? "").filter { $0.isNumber }) ?? 0

            var detailURL = "\(base)/playlist/\(playlistKey)"
            if let pLink = pkeyLink,
               let firstVKey = capture("viewkey=([^&\"#\\s]+)", in: pLink) {
                detailURL += "#vkey=\(firstVKey)"
            }
            results.append(AccountPlaylist(
                id: playlistKey,
                title: title,
                thumbURL: thumb,
                videoCount: count,
                url: detailURL
            ))
        }
        return results
    }

    func parsePlaylistVideos(_ html: String) -> [Video] {
        let patterns = [
            "<li[^>]*class=\"[^\"]*playlistRedesign__video[^\"]*\"[^>]*>[\\s\\S]*?</li>",
            "<li[^>]*class=\"[^\"]*playlist-item[^\"]*\"[^>]*>[\\s\\S]*?</li>"
        ]
        let blocks = patterns.flatMap { matches($0, in: html) }
        var results: [Video] = []
        var seen = Set<String>()

        for text in blocks {
            guard let rawHref = capture("href=\"([^\"]*view_video\\.php\\?viewkey=[^\"]+)\"", in: text)
                    ?? capture("href=\"([^\"]*viewkey=[^\"]+)\"", in: text),
                  let key = capture("viewkey=([^&\"#\\s]+)", in: decodeEntities(rawHref)),
                  !key.isEmpty,
                  seen.insert(key).inserted else { continue }
            let title = clean(
                capture("class=\"[^\"]*playlistRedesign__video__title[^\"]*\"[^>]*>([\\s\\S]*?)<", in: text)
                ?? capture("alt=\"([^\"]+)\"", in: text)
                ?? capture("title=\"([^\"]+)\"", in: text)
            )
            if isBannedText(title) { continue }
            let thumb = bestThumbURL(in: text)
            let duration = clean(
                capture("<span[^>]*class=\"[^\"]*time[^\"]*\"[^>]*>([^<]+)</span>", in: text)
                ?? capture("class=\"[^\"]*(?:duration|time)[^\"]*\"[^>]*>([^<]+)<", in: text)
            )
            results.append(Video(
                video_id: key,
                title: title ?? "Vidéo",
                duration: duration,
                views: nil,
                rating: nil,
                ratings: nil,
                publish_date: nil,
                thumb: thumb,
                default_thumb: thumb,
                thumbs: thumb.map { [Thumb(size: "480x270", width: "480", height: "270", src: $0)] },
                tags: nil,
                pornstars: nil,
                categories: nil,
                url: "\(base)/view_video.php?viewkey=\(key)",
                segment: "straight"
            ))
        }
        return results
    }

    // MARK: - V35: Subscriptions (Stars + Models + Channels + Users — Logged-In Resilient)

    func parseSubscriptions(_ html: String, excludingUsername: String = "") -> [ProfileResult] {
        // Strip non-subscription noise (headers, menus, footer thumbs, "suggested" boxes) BEFORE slicing
        let sanitized = stripNonSubscriptionChrome(from: html)
        let excludedLower = excludingUsername.lowercased()

        var out: [ProfileResult] = []
        var seen = Set<String>()

        func appendIfUnique(_ profile: ProfileResult) {
            let normalized = AccountSession.normalizedSubscription(profile)
            if let slug = ModernAPIService.extractProfileSlug(from: normalized.path)?.lowercased(),
               !excludedLower.isEmpty, slug == excludedLower {
                return
            }
            guard !isBannedText(normalized.name), !isBannedText(normalized.path) else { return }
            if let idx = out.firstIndex(where: { $0.id == normalized.id }) {
                // Enrich missing avatar or stats if found in another sub-block
                let cur = out[idx]
                if (cur.avatarURL ?? "").isEmpty, let av = normalized.avatarURL, !av.isEmpty {
                    out[idx] = ProfileResult(
                        id: cur.id,
                        name: cur.name,
                        kind: cur.kind,
                        avatarURL: av,
                        videoCountText: cur.videoCountText ?? normalized.videoCountText,
                        viewsText: cur.viewsText ?? normalized.viewsText,
                        path: cur.path
                    )
                }
                return
            }
            guard seen.insert(normalized.id).inserted else { return }
            out.append(normalized)
        }

        // 1. Sub-tab 1 (`/users/<u>/subscriptions`): `.bigThumbWrapper` (including `.camShowOn` & logged-in `#profileBlockReport`) and `.boxUserSlim`
        let memberCards = cardSlices(
            startingWith: "<(?:div|li)\\b[^>]*class=\"[^\"]*(?:\\bbigThumbWrapper\\b|\\bboxUserSlim\\b)[^\"]*\"[^>]*>",
            maxLength: 4500,
            in: sanitized
        )
        for rawCard in memberCards {
            if let p = parseMemberSubscriptionCard(rawCard, excludedLower: excludedLower) {
                appendIfUnique(p)
            }
        }

        // 2. Sub-tab 3 (`/users/<u>/channel_subscriptions` & `/channels`): `<li class="channelSubChannelWig">` + `.channelsListWrapper`
        for ch in parseChannels(sanitized) {
            appendIfUnique(ch)
        }

        // 3. Sub-tab 2 (`/users/<u>/pornstar_subscriptions` & `/pornstars`): `.pornstarWrap` / `.performerCard`
        for ps in parsePornstars(sanitized) {
            appendIfUnique(ps)
        }

        // 4. Scoped fallback inside `bigThumbList` / `subscriptionsWrapper` / `channelSubWidgetContainer` `<li>` blocks
        if out.isEmpty {
            let scopedContainers = matches(
                "<(?:ul|div)[^>]*class=\"[^\"]*(?:bigThumbList|subscriptionsWrapper|channelSubWidgetContainer|pornstarList)[^\"]*\"[^>]*>[\\s\\S]*?</(?:ul|div)>",
                in: sanitized
            )
            for container in scopedContainers {
                for liSlice in cardSlices(startingWith: "<li\\b[^>]*>", maxLength: 3500, in: container) {
                    if let p = parseMemberSubscriptionCard(liSlice, excludedLower: excludedLower) {
                        appendIfUnique(p)
                    }
                }
            }
        }

        return out
    }

    /// Fallback extractor for `/subscriptions` (`subscriptionsVideosWrapper`), extracting unique subscribed creators from the feed.
    func parseSubscriptionFeedCreators(_ html: String, excludingUsername: String = "") -> [ProfileResult] {
        let excludedLower = excludingUsername.lowercased()
        let scope = capture("<div[^>]*class=\"[^\"]*subscriptionsVideosWrapper[^\"]*\"[^>]*>([\\s\\S]*)", in: html) ?? ""
        guard !scope.isEmpty else { return [] }

        var results: [ProfileResult] = []
        var seen = Set<String>()

        let uploaderPattern = "<a\\b[^>]*href=\"(/(?:pornstar|model|channels?|users?)/[A-Za-z0-9_.-]+)\"[^>]*class=\"[^\"]*(?:uploaderLink|usernameLink)[^\"]*\"[^>]*>([\\s\\S]*?)</a>"
        let reversePattern = "<a\\b[^>]*class=\"[^\"]*(?:uploaderLink|usernameLink)[^\"]*\"[^>]*href=\"(/(?:pornstar|model|channels?|users?)/[A-Za-z0-9_.-]+)\"[^>]*>([\\s\\S]*?)</a>"

        for pat in [uploaderPattern, reversePattern] {
            for m in matches(pat, in: scope) {
                guard let rawHref = capture("href=\"(/(?:pornstar|model|channels?|users?)/[A-Za-z0-9_.-]+)\"", in: m),
                      let slug = ModernAPIService.extractProfileSlug(from: rawHref),
                      slug.lowercased() != excludedLower else { continue }
                let name = clean(capture(">([\\s\\S]*?)</a>", in: m)) ?? humanizeSlug(slug)
                let kind = profileKind(forHref: rawHref)
                let path = normalizedAbsoluteProfilePath(rawHref: rawHref, kind: kind, slug: slug)
                let item = AccountSession.normalizedSubscription(ProfileResult(
                    id: path,
                    name: name,
                    kind: kind,
                    avatarURL: nil,
                    videoCountText: nil,
                    viewsText: nil,
                    path: path
                ))
                guard !isBannedText(item.name), seen.insert(item.id).inserted else { continue }
                results.append(item)
            }
        }
        return results
    }

    private func parseMemberSubscriptionCard(_ rawCard: String, excludedLower: String) -> ProfileResult? {
        // Remove logged-in `#profileBlockReport` and kebab action menus so their inner links/titles never interfere
        let card = rawCard
            .replacingOccurrences(of: "<div[^>]*id=\"profileBlockReport\"[^>]*>[\\s\\S]*?</div>\\s*</div>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "<div[^>]*class=\"[^\"]*profileKebabMenuOptions[^\"]*\"[^>]*>[\\s\\S]*?</ul>\\s*</div>", with: "", options: .regularExpression)

        // Stop before any closing `</ul>` if this slice was the last card in a `<ul>`
        let bounded: String = {
            if let ulEnd = card.range(of: "</ul>", options: .caseInsensitive) {
                return String(card[..<ulEnd.lowerBound])
            }
            return card
        }()

        let rawHref = capture("class=\"[^\"]*(?:userLink|usernameLink|pornStarLink|pornstarLink)[^\"]*\"[^>]*href=\"(/(?:pornstar|model|channels?|users?)/[^\"?#]+)\"", in: bounded)
            ?? capture("href=\"(/(?:pornstar|model|channels?|users?)/[^\"?#]+)\"[^>]*class=\"[^\"]*(?:userLink|usernameLink|pornStarLink|pornstarLink)[^\"]*\"", in: bounded)
            ?? capture("href=\"(/(?:pornstar|model|channels?|users?)/[^\"?#]+)\"", in: bounded)

        guard let href = rawHref,
              let slug = ModernAPIService.extractProfileSlug(from: href),
              !slug.isEmpty else { return nil }

        let slugLower = slug.lowercased()
        let reserved: Set<String> = ["login", "signup", "discover", "search", "logout", "videos_overview", "subscriptions", "pornstar_subscriptions", "channel_subscriptions", "subscribers"]
        guard slugLower != excludedLower, !reserved.contains(slugLower) else { return nil }

        // Prefer explicit `usernameLink` text -> `a.userLink[title]` -> `img[title]` -> non-generic `img[alt]` -> humanized slug
        let candidates: [String?] = [
            clean(capture("<a[^>]*class=\"[^\"]*usernameLink[^\"]*\"[^>]*>([\\s\\S]*?)</a>", in: bounded)),
            clean(capture("<a[^>]*class=\"[^\"]*pornStarLink[^\"]*\"[^>]*>([\\s\\S]*?)</a>", in: bounded)),
            clean(capture("<a[^>]*class=\"[^\"]*userLink[^\"]*\"[^>]*title=\"([^\"]+)\"", in: bounded)),
            clean(capture("<a[^>]*title=\"([^\"]+)\"[^>]*class=\"[^\"]*userLink[^\"]*\"", in: bounded)),
            clean(capture("<img[^>]*title=\"([^\"]+)\"", in: bounded)),
            clean(capture("<img[^>]*alt=\"([^\"]+)\"", in: bounded))
        ]

        let resolvedName = candidates
            .compactMap { $0 }
            .first(where: { !isGenericAvatarLabel($0) })
            ?? humanizeSlug(slug)

        let avatar = bestAvatarURL(in: bounded)
        let videosCount = clean(capture("([0-9.,KMBkmb]+)\\s*(?:vidéos|videos|vidéo|video)", in: bounded))
        let subsCount = clean(capture("([0-9.,KMBkmb]+)\\s*(?:abonnés|subscribers)", in: bounded))

        let kind = profileKind(forHref: href)
        let fullPath = normalizedAbsoluteProfilePath(rawHref: href, kind: kind, slug: slug)

        return AccountSession.normalizedSubscription(ProfileResult(
            id: fullPath,
            name: resolvedName,
            kind: kind,
            avatarURL: avatar,
            videoCountText: videosCount.map { "\($0) vidéos" },
            viewsText: subsCount.map { "\($0) abonnés" },
            path: fullPath
        ))
    }

    private func stripNonSubscriptionChrome(from html: String) -> String {
        var s = html
        // Remove footer thumbnails and "suggested" boxes so only actual subscriptions are parsed
        let noisePatterns = [
            "<ul[^>]*class=\"[^\"]*\\bfooterThumbs\\b[^\"]*\"[^>]*>[\\s\\S]*?</ul>",
            "<div[^>]*class=\"[^\"]*\\bsuggestedBox\\b[^\"]*\"[^>]*>[\\s\\S]*?</div>\\s*</div>"
        ]
        for pat in noisePatterns {
            s = s.replacingOccurrences(of: pat, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return s
    }

    private func isGenericAvatarLabel(_ value: String) -> Bool {
        let lower = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty || lower.count < 2 { return true }
        let genericPhrases = [
            "avatar d'utilisateur",
            "avatar de l'utilisateur",
            "avatar de la chaîne",
            "avatar de chaine",
            "user avatar",
            "channel avatar",
            "profile picture",
            "photo de profil",
            "abonnements",
            "membres",
            "pornstars",
            "chaînes",
            "abonné",
            "s'abonner",
            "se désabonner"
        ]
        return genericPhrases.contains { lower == $0 || lower.contains("avatar d") || lower == "avatar" }
    }

    // MARK: - Profile Header Extraction (V38 Complete Rich Profile Metadata)

    struct RichProfileHeaderMetadata {
        let displayName: String?
        let coverURL: String?
        let avatarURL: String?
        let isVerified: Bool
        let hasAward: Bool
        let rankText: String?
        let subscribersText: String?
        let viewsText: String?
        let videosCountText: String?
        let bioText: String?
    }

    func extractRichProfileHeaderInfo(from html: String) -> RichProfileHeaderMetadata {
        let displayName = clean(
            capture("<h1[^>]*class=\"[^\"]*js-profile-header-title[^\"]*\"[^>]*>([\\s\\S]{1,200}?)</h1>", in: html)
            ?? capture("<section[^>]*id=\"channelsProfile\"[\\s\\S]{0,1600}?<div[^>]*class=\"[^\"]*channelName[^\"]*\"[^>]*>\\s*<h1[^>]*>([\\s\\S]{1,200}?)</h1>", in: html)
            ?? capture("<div[^>]*class=\"[^\"]*nameSubscribe[^\"]*\"[\\s\\S]{0,400}?<h1[^>]*>([\\s\\S]{1,200}?)</h1>", in: html)
        )

        let rawCover = capture("<div[^>]*id=\"communityProfileWrapper\"[\\s\\S]{0,800}?<div[^>]*class=\"[^\"]*imageWrapper[^\"]*\"[^>]*>\\s*<img[^>]*src=\"(https?://[^\"]+)\"", in: html)
            ?? capture("<section[^>]*id=\"channelsProfile\"[\\s\\S]{0,800}?<div[^>]*class=\"[^\"]*cover[^\"]*\"[^>]*>\\s*<img[^>]*src=\"(https?://[^\"]+)\"", in: html)
            ?? capture("id=\"coverPictureDefault\"[^>]*src=\"(https?://[^\"]+)\"", in: html)
        let coverURL = rawCover.map { decodeEntities($0) }.flatMap { $0.contains("blank.gif") ? nil : $0 }

        let rawAvatar = capture("id=\"getAvatar\"[^>]*src=\"(https?://[^\"]+)\"", in: html)
            ?? capture("<div[^>]*class=\"[^\"]*channelInformation[^\"]*\"[\\s\\S]{0,600}?<div[^>]*class=\"[^\"]*avatar[^\"]*\"[^>]*>\\s*<img[^>]*src=\"(https?://[^\"]+)\"", in: html)
            ?? capture("class=\"[^\"]*avatarWrapper[^\"]*\"[\\s\\S]{0,400}?<img[^>]*src=\"(https?://[^\"]+)\"", in: html)
            ?? capture("class=\"[^\"]*avatar[^\"]*\"[\\s\\S]{0,400}?<img[^>]*src=\"(https?://[^\"]+)\"", in: html)
            ?? capture("property=\"og:image\"\\s+content=\"(https?://[^\"]+)\"", in: html)
        let avatarURL = rawAvatar.map { decodeEntities($0) }.flatMap { $0.contains("blank.gif") ? nil : $0 }

        let headerSlice = String(html.prefix(45000))
        let isVerified = headerSlice.range(of: "class=\"[^\"]*(?:verified-icon|producer-icon|verifiedBadge)[^\"]*\"", options: .regularExpression) != nil
        let hasAward = headerSlice.range(of: "class=\"[^\"]*(?:trophyPornStar|trophyChannel)[^\"]*\"", options: .regularExpression) != nil

        var rankText: String?
        var subscribersText: String?
        var viewsText: String?
        var videosCountText: String?

        // 1. Mobile Pornstar / Model `.mobileRanks`
        if let ranksBlock = capture("<div[^>]*class=\"[^\"]*mobileRanks[^\"]*\"[^>]*>([\\s\\S]{0,2500}?)</button>", in: html) {
            let infoBlocks = matches("<span[^>]*class=\"[^\"]*rankInfo[^\"]*\"[^>]*>[\\s\\S]{0,500}?</span>\\s*</span>", in: ranksBlock + "</span>")
            for info in infoBlocks {
                guard let val = clean(capture("<span[^>]*class=\"[^\"]*bold[^\"]*\"[^>]*>\\s*([0-9.,KMBkmb]+)", in: info)),
                      let lbl = clean(capture("<span>([^<]+)</span>\\s*</span>$", in: info) ?? capture("<span>([^<]+)</span>", in: info)) else {
                    continue
                }
                let lower = lbl.lowercased()
                if lower.contains("class") || lower.contains("rang") || lower.contains("rank") {
                    rankText = "#\(val)"
                } else if lower.contains("vue") || lower.contains("view") {
                    viewsText = val
                } else if lower.contains("abonn") || lower.contains("sub") {
                    subscribersText = val
                } else if lower.contains("vid") {
                    videosCountText = val
                }
            }
        }

        // 2. Channel `.channelStats`
        if let chBlock = capture("<div[^>]*class=\"[^\"]*channelStats[^\"]*\"[^>]*>([\\s\\S]{0,1600}?)</ul>", in: html) {
            let liBlocks = matches("<li>[\\s\\S]{0,300}?</li>", in: chBlock)
            for li in liBlocks {
                guard let val = clean(capture("<div>([^<]+)</div>", in: li)) else { continue }
                let stripped = clean(li.replacingOccurrences(of: "<div>[^<]+</div>", with: " ", options: .regularExpression))?.lowercased() ?? ""
                if stripped.contains("rang") || stripped.contains("rank") {
                    rankText = rankText ?? "#\(val)"
                } else if stripped.contains("abonn") || stripped.contains("sub") {
                    subscribersText = subscribersText ?? val
                } else if stripped.contains("vid") {
                    videosCountText = videosCountText ?? val
                } else if stripped.contains("vue") || stripped.contains("view") {
                    viewsText = viewsText ?? val
                }
            }
        }

        // 3. Fallbacks for desktop / user profile stats
        if subscribersText == nil {
            subscribersText = clean(
                capture("data-title=\"Subscribers[^\"]*\"[^>]*>\\s*([0-9.,KMBkmb]+)", in: html)
                ?? capture("class=\"[^\"]*subscribersCount[^\"]*\"[^>]*>\\s*([0-9.,KMBkmb]+)", in: html)
                ?? capture("([0-9.,KMBkmb]+)\\s*(?:Subscribers|Abonnés|abonnés)", in: html)
            )
        }
        if viewsText == nil {
            viewsText = clean(
                capture("data-title=\"Video Views[^\"]*\"[^>]*>\\s*([0-9.,KMBkmb]+)", in: html)
                ?? capture("([0-9.,KMBkmb]+)\\s*(?:Video Views|Vues de la vidéo|Vues)", in: headerSlice)
            )
        }

        var bioText: String?
        if let rawDesc = capture("<p[^>]*class=\"[^\"]*description[^\"]*\"[^>]*>([\\s\\S]{1,1400}?)</p>", in: html)
            ?? capture("<div[^>]*class=\"[^\"]*(?:bio|aboutMeText)[^\"]*\"[^>]*>([\\s\\S]{1,1400}?)</div>", in: html) {
            let withoutHeading = rawDesc.replacingOccurrences(
                of: "<span[^>]*class=\"[^\"]*descriptionHeader[^\"]*\"[^>]*>[\\s\\S]*?</span>",
                with: "",
                options: .regularExpression
            )
            if let cleaned = clean(withoutHeading), cleaned.count >= 8 {
                bioText = cleaned
            }
        }

        return RichProfileHeaderMetadata(
            displayName: displayName,
            coverURL: coverURL,
            avatarURL: avatarURL,
            isVerified: isVerified,
            hasAward: hasAward,
            rankText: rankText,
            subscribersText: subscribersText,
            viewsText: viewsText,
            videosCountText: videosCountText,
            bioText: bioText
        )
    }

    func extractProfileHeaderInfo(from html: String) -> (avatarURL: String?, subscribersText: String?) {
        let rich = extractRichProfileHeaderInfo(from: html)
        return (rich.avatarURL, rich.subscribersText)
    }

    // MARK: - Pornstars & Channels (Directory + Search + Subscriptions Sub-Tabs)

    func parsePornstars(_ html: String) -> [ProfileResult] {
        var out: [ProfileResult] = []
        var seen = Set<String>()

        let slices = cardSlices(
            startingWith: "<div\\b[^>]*class=\"[^\"]*(?:\\bpornstarWrap\\b|\\bperformerCard\\b)[^\"]*\"[^>]*>",
            maxLength: 4200,
            in: html
        )

        for rawBlock in slices {
            let block: String = {
                if let ulEnd = rawBlock.range(of: "</ul>", options: .caseInsensitive) {
                    return String(rawBlock[..<ulEnd.lowerBound])
                }
                return rawBlock
            }()

            guard let rawHref = capture("<a[^>]*href=\"(/(?:pornstar|model)/[^\"?#]+)\"", in: block),
                  let slug = ModernAPIService.extractProfileSlug(from: rawHref),
                  !slug.isEmpty else { continue }

            // Handle nested `<div class="performerNameInfo">First <span class="lastName">Last</span></div>` cleanly!
            let name = clean(
                capture("<div[^>]*class=\"[^\"]*performerNameInfo[^\"]*\"[^>]*>([\\s\\S]*?)</div>", in: block)
                ?? capture("<span[^>]*class=\"[^\"]*pornStarName[^\"]*\"[^>]*>([\\s\\S]*?)</span>", in: block)
                ?? capture("<div[^>]*class=\"[^\"]*performerCardName[^\"]*\"[^>]*>([\\s\\S]*?)</div>", in: block)
                ?? capture("<img[^>]*class=\"[^\"]*pornstarThumb[^\"]*\"[^>]*alt=\"([^\"]+)\"", in: block)
                ?? capture("<img[^>]*alt=\"([^\"]+)\"", in: block)
                ?? capture("<a[^>]*href=\"/(?:pornstar|model)/[^\"]+\"[^>]*title=\"([^\"]+)\"", in: block)
            )
            let finalName = (name.flatMap { isGenericAvatarLabel($0) ? nil : $0 }) ?? humanizeSlug(slug)
            guard !isBannedText(finalName) else { continue }

            let avatar = bestAvatarURL(in: block)
            let videos = clean(capture("class=\"videos performerCount\"[^>]*>([\\s\\S]*?)</div>", in: block))
                ?? clean(capture("<span[^>]*class=\"[^\"]*videosNumber[^\"]*\"[^>]*>([^<]+)</span>", in: block))
                ?? clean(capture("([0-9.,KMBkmb]+)\\s*(?:Videos|Vidéos|vidéos|videos)", in: block)).map { "\($0) vidéos" }
            let views = clean(capture("class=\"views performerCount\"[^>]*>([\\s\\S]*?)</div>", in: block))
                ?? clean(capture("<span[^>]*class=\"[^\"]*viewsNumber[^\"]*\"[^>]*>([^<]+)</span>", in: block))

            let kind: ProfileKind = rawHref.lowercased().hasPrefix("/model/") ? .models : .pornstars
            let fullPath = normalizedAbsoluteProfilePath(rawHref: rawHref, kind: kind, slug: slug)
            let item = AccountSession.normalizedSubscription(ProfileResult(
                id: fullPath,
                name: finalName,
                kind: kind,
                avatarURL: avatar,
                videoCountText: videos,
                viewsText: views,
                path: fullPath
            ))
            guard seen.insert(item.id).inserted else { continue }
            out.append(item)
        }
        return out
    }

    func parseChannels(_ html: String) -> [ProfileResult] {
        var out: [ProfileResult] = []
        var seen = Set<String>()

        // 1. Sub-tab `/users/<u>/channel_subscriptions`: `<li class="channelSubChannelWig">...</li>`
        let subSlices = cardSlices(
            startingWith: "<li\\b[^>]*class=\"[^\"]*\\bchannelSubChannelWig\\b[^\"]*\"[^>]*>",
            maxLength: 3500,
            in: html
        )
        for rawBlock in subSlices {
            let block: String = {
                if let ulEnd = rawBlock.range(of: "</ul>", options: .caseInsensitive) {
                    return String(rawBlock[..<ulEnd.lowerBound])
                }
                return rawBlock
            }()

            guard let rawHref = capture("href=\"(/channels?/[^\"?#]+)\"", in: block),
                  let slug = ModernAPIService.extractProfileSlug(from: rawHref),
                  !slug.isEmpty else { continue }

            let name = clean(
                capture("<div[^>]*class=\"[^\"]*wtitle[^\"]*\"[^>]*>[\\s\\S]*?<a[^>]*>([\\s\\S]*?)</a>", in: block)
                ?? capture("<a[^>]*href=\"/channels?/[^\"]+\"[^>]*title=\"([^\"]+)\"", in: block)
                ?? capture("<img[^>]*alt=\"([^\"]+)\"", in: block)
            )
            let finalName = (name.flatMap { isGenericAvatarLabel($0) ? nil : $0 }) ?? humanizeSlug(slug)
            guard !isBannedText(finalName) else { continue }

            let avatar = bestAvatarURL(in: block)
            let videos = clean(capture("([0-9.,KMBkmb]+)\\s*(?:Videos|Vidéos|vidéos|videos)", in: block)).map { "\($0) vidéos" }
            let rank = clean(capture("<div[^>]*class=\"[^\"]*rank[^\"]*\"[^>]*>([\\s\\S]*?)</div>", in: block))
                .flatMap { $0.replacingOccurrences(of: "Rank:", with: "Rang", options: .caseInsensitive) }

            let fullPath = normalizedAbsoluteProfilePath(rawHref: rawHref, kind: .channels, slug: slug)
            let item = AccountSession.normalizedSubscription(ProfileResult(
                id: fullPath,
                name: finalName,
                kind: .channels,
                avatarURL: avatar,
                videoCountText: videos,
                viewsText: rank,
                path: fullPath
            ))
            if seen.insert(item.id).inserted {
                out.append(item)
            }
        }

        // 2. Directory & Search `/channels`: `<div class="...channelsListWrapper...">`
        let dirSlices = cardSlices(
            startingWith: "<div\\b[^>]*class=\"[^\"]*\\bchannelsListWrapper\\b[^\"]*\"[^>]*>",
            maxLength: 4200,
            in: html
        )
        for block in dirSlices {
            guard let rawHref = capture("href=\"(/channels?/[^\"?#]+)\"", in: block),
                  let slug = ModernAPIService.extractProfileSlug(from: rawHref),
                  !slug.isEmpty else { continue }

            let name = clean(
                capture("class=\"[^\"]*usernameLink[^\"]*\"[^>]*>([\\s\\S]*?)</a>", in: block)
                ?? capture("<a[^>]*href=\"/channels?/[^\"]+\"[^>]*title=\"([^\"]+)\"", in: block)
                ?? capture("<img[^>]*alt=\"([^\"]+)\"", in: block)
            )
            let finalName = (name.flatMap { isGenericAvatarLabel($0) ? nil : $0 }) ?? humanizeSlug(slug)
            guard !isBannedText(finalName) else { continue }

            let avatar = bestAvatarURL(in: block)
            let videos = clean(capture("Videos<span>([^<]+)</span>", in: block)).map { "\($0) vidéos" }
                ?? clean(capture("([0-9,]+)\\s*(?:Videos|Vidéos|vidéos|videos)", in: block)).map { "\($0) vidéos" }
            let subs = clean(capture("Video Views<span>([^<]+)</span>", in: block)).map { "\($0) vues" }
                ?? clean(capture("([0-9.,KMBkmb]+)\\s*(?:Subscribers|Abonnés|abonnés)", in: block)).map { "\($0) abonnés" }

            let fullPath = normalizedAbsoluteProfilePath(rawHref: rawHref, kind: .channels, slug: slug)
            let item = AccountSession.normalizedSubscription(ProfileResult(
                id: fullPath,
                name: finalName,
                kind: .channels,
                avatarURL: avatar,
                videoCountText: videos,
                viewsText: subs,
                path: fullPath
            ))
            if seen.insert(item.id).inserted {
                out.append(item)
            }
        }

        return out
    }

    // MARK: - Thumbnail & URL Helpers

    private func bestThumbURL(in block: String) -> String? {
        let patterns = [
            "data-poster=\"(https?://[^\"]+)\"",
            "data-path=\"(https?://[^\"]+)\"",
            "data-mediumthumb=\"(https?://[^\"]+)\"",
            "data-thumb_url=\"(https?://[^\"]+)\"",
            "data-src=\"(https?://[^\"]+)\"",
            "<img[^>]*src=\"(https?://[^\"]+)\""
        ]
        var candidates: [String] = []
        for pat in patterns {
            if let raw = capture(pat, in: block) {
                let decoded = decodeEntities(raw)
                if !decoded.hasPrefix("data:"), !decoded.contains("blank.gif"), !candidates.contains(decoded) {
                    candidates.append(decoded)
                }
            }
        }
        return Self.selectBestResolutionURL(from: candidates)
    }

    private func bestAvatarURL(in block: String) -> String? {
        let patterns = [
            "data-thumb_url=\"(https?://[^\"]+)\"",
            "data-src=\"(https?://[^\"]+)\"",
            "data-mediabook=\"(https?://[^\"]+)\"",
            "<img[^>]*src=\"(https?://[^\"]+)\""
        ]
        for pat in patterns {
            if let raw = capture(pat, in: block) {
                let decoded = decodeEntities(raw)
                if !decoded.hasPrefix("data:"), !decoded.contains("blank.gif"), !decoded.contains("sprite") {
                    return decoded
                }
            }
        }
        return nil
    }

    static func selectBestResolutionURL(from urls: [String]) -> String? {
        let valid = urls.filter { !$0.isEmpty && !$0.hasPrefix("data:") && !$0.contains("blank.gif") }
        guard !valid.isEmpty else { return nil }
        return valid.max { scoreThumbnailURL($0) < scoreThumbnailURL($1) }
    }

    static func scoreThumbnailURL(_ url: String) -> Int {
        let lower = url.lowercased()
        if lower.contains("1280:720") || lower.contains("1280x720") { return 100 }
        if lower.contains("960:540") || lower.contains("960x540") { return 90 }
        if lower.contains("640:360") || lower.contains("640x360") { return 80 }
        if lower.contains("480:270") || lower.contains("480x270") { return 70 }
        if lower.contains("rs:fill:") { return 65 }
        if lower.contains("320:240") || lower.contains("320x240") { return 30 }
        if lower.contains("160:120") || lower.contains("160x120") { return 10 }
        return 50
    }

    private func profileKind(forHref href: String) -> ProfileKind {
        let lower = href.lowercased()
        if lower.hasPrefix("/channel") || lower.contains("/channels/") { return .channels }
        if lower.hasPrefix("/pornstar/") || lower.contains("/pornstar/") { return .pornstars }
        return .models
    }

    private func normalizedAbsoluteProfilePath(rawHref: String, kind: ProfileKind, slug: String) -> String {
        if rawHref.lowercased().contains("videos_overview") {
            return "\(base)/pornstar/\(slug)"
        }
        if rawHref.hasPrefix("http://") {
            return "https://" + String(rawHref.dropFirst(7))
        }
        if rawHref.hasPrefix("https://") {
            return rawHref
        }
        let cleanHref = rawHref.hasPrefix("/") ? rawHref : "/" + rawHref
        return base + cleanHref
    }

    private func isBannedText(_ text: String?) -> Bool {
        guard let t = text?.lowercased(), !t.isEmpty else { return false }
        let banned = ["gay", "trans", "shemale", "sissy", "bisexual", "twink"]
        return banned.contains { t.contains($0) }
    }

    private func humanizeSlug(_ slug: String) -> String {
        slug.replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
    }

    // MARK: - Card-Start Slicing & Regex Primitives

    /// Slices `html` from each regex match of `startPattern` up to the next match (capped at `maxLength`),
    /// preventing nested `<div>` or `<li>` tags (like `#profileBlockReport` or `.profileKebabMenu`) from truncating a card.
    private func cardSlices(startingWith startPattern: String, maxLength: Int, in html: String) -> [String] {
        guard let rx = try? NSRegularExpression(pattern: startPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        let ns = html as NSString
        let totalLength = ns.length
        let found = rx.matches(in: html, range: NSRange(location: 0, length: totalLength))
        guard !found.isEmpty else { return [] }

        var slices: [String] = []
        slices.reserveCapacity(found.count)
        for i in 0..<found.count {
            let start = found[i].range.location
            let nextStart = (i + 1 < found.count) ? found[i + 1].range.location : totalLength
            let end = min(nextStart, start + maxLength)
            if end > start {
                slices.append(ns.substring(with: NSRange(location: start, length: end - start)))
            }
        }
        return slices
    }

    private func matches(_ pattern: String, in text: String) -> [String] {
        guard let rx = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        let ns = text as NSString
        return rx.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    private func capture(_ pattern: String, in text: String) -> String? {
        guard let rx = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return nil }
        let ns = text as NSString
        guard let m = rx.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 else { return nil }
        let r = m.range(at: 1)
        return r.location != NSNotFound ? ns.substring(with: r) : nil
    }

    private func decodeEntities(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    private func clean(_ raw: String?) -> String? {
        guard var s = raw else { return nil }
        s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        s = decodeEntities(s)
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    private func parseViews(_ raw: String?) -> Int? {
        guard let raw = clean(raw) else { return nil }
        let token = raw
            .replacingOccurrences(of: "(?i)\\b(?:vues|views|vue|view)\\b", with: "", options: .regularExpression)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        guard !token.isEmpty else { return nil }
        if token.hasSuffix("K"), let v = Double(token.dropLast()) { return Int(v * 1_000) }
        if token.hasSuffix("M"), let v = Double(token.dropLast()) { return Int(v * 1_000_000) }
        if token.hasSuffix("B"), let v = Double(token.dropLast()) { return Int(v * 1_000_000_000) }
        return Int(token.filter { $0.isNumber })
    }
}
