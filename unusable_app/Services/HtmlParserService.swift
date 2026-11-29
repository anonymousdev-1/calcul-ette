//
//  HtmlParserService.swift
//  unusable_app
//
//  V28: Native HTML parser - zero dependencies
//

import Foundation

final class HtmlParserService {
    static let shared = HtmlParserService()
    private init() {}
    
    func parseProfiles(_ html: String, kind: ProfileKind) -> [ProfileResult] {
        var results: [ProfileResult] = []
        let pattern = #"class="performerCard"[^>]*>.*?data-username="([^"]+)".*?<img[^>]+src="([^"]+)"[^>]*>.*?<a[^>]+class="userLink"[^>]*>([^<]+)</a>"#
        let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
        let matches = regex?.matches(in: html, range: NSRange(html.startIndex..., in: html)) ?? []
        
        for m in matches {
            guard let uRange = Range(m.range(at: 1), in: html),
                  let imgRange = Range(m.range(at: 2), in: html),
                  let nRange = Range(m.range(at: 3), in: html) else { continue }
            let username = String(html[uRange])
            let avatar = String(html[imgRange])
            let name = String(html[nRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let path = "https://www.pornhub.com/\(kind == .pornstars ? "pornstar" : "channels")/\(username)"
            results.append(ProfileResult(id: username, name: name, kind: kind,
                                         avatarURL: avatar, videoCountText: nil, viewsText: nil, path: path))
        }
        return results
    }
    
    func parseVideos(_ html: String) -> [Video] {
        var results: [Video] = []
        let pattern = #"data-video-vkey="([^"]+)"[^>]*>.*?<img[^>]+src="([^"]+)"[^>]*>.*?<a[^>]+class="videoTitle"[^>]*>([^<]+)</a>.*?<span[^>]+class="duration"[^>]*>([^<]+)</span>.*?<span[^>]+class="views"[^>]*>([^<]+)</span>"#
        let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
        let matches = regex?.matches(in: html, range: NSRange(html.startIndex..., in: html)) ?? []
        
        for m in matches {
            guard let idRange = Range(m.range(at: 1), in: html),
                  let thumbRange = Range(m.range(at: 2), in: html),
                  let titleRange = Range(m.range(at: 3), in: html),
                  let durRange = Range(m.range(at: 4), in: html),
                  let viewsRange = Range(m.range(at: 5), in: html) else { continue }
            let viewsStr = String(html[viewsRange]).replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "K", with: "000")
            let v = Video(id: String(html[idRange]), video_id: String(html[idRange]),
                          title: String(html[titleRange]).trimmingCharacters(in: .whitespacesAndNewlines),
                          duration: String(html[durRange]),
                          views: Int(viewsStr),
                          rating: nil, publish_date: nil,
                          thumb: String(html[thumbRange]), default_thumb: String(html[thumbRange]),
                          thumbs: nil, tags: nil, pornstars: nil, categories: nil,
                          url: "https://www.pornhub.com/view_video.php?viewkey=\(String(html[idRange]))",
                          segment: "straight")
            results.append(v)
        }
        return results
    }
    
    func parsePlaylists(_ html: String) -> [AccountPlaylist] {
        var results: [AccountPlaylist] = []
        let pattern = #"class="playlistWrapperUpdated"[^>]*>.*?<img[^>]+class="playlistThumb"[^>]+src="([^"]+)"[^>]*>.*?<a[^>]+class="playlistTitle"[^>]*>([^<]+)</a>.*?<span[^>]+class="videosCount"[^>]*>([^<]+)</span>.*?href="([^"]+)""#
        let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
        let matches = regex?.matches(in: html, range: NSRange(html.startIndex..., in: html)) ?? []
        
        for m in matches {
            guard let imgRange = Range(m.range(at: 1), in: html),
                  let titleRange = Range(m.range(at: 2), in: html),
                  let countRange = Range(m.range(at: 3), in: html),
                  let hrefRange = Range(m.range(at: 4), in: html) else { continue }
            let title = String(html[titleRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let thumb = String(html[imgRange])
            let countStr = String(html[countRange]).replacingOccurrences(of: " videos", with: "").replacingOccurrences(of: " video", with: "")
            let count = Int(countStr) ?? 0
            let path = String(html[hrefRange])
            let id = path.components(separatedBy: "/").last ?? UUID().uuidString
            results.append(AccountPlaylist(id: id, title: title, thumbURL: thumb, videoCount: count, url: "https://www.pornhub.com\(path)"))
        }
        return results
    }
    
    func parseSubscriptions(_ html: String) -> [ProfileResult] {
        var results: [ProfileResult] = []
        let pattern = #"<a[^>]+class="userLink"[^>]+href="([^"]+)"[^>]*>.*?<img[^>]+src="([^"]+)"[^>]*>.*?<span[^>]*>([^<]+)</span>"#
        let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
        let matches = regex?.matches(in: html, range: NSRange(html.startIndex..., in: html)) ?? []
        
        for m in matches {
            guard let hrefRange = Range(m.range(at: 1), in: html),
                  let imgRange = Range(m.range(at: 2), in: html),
                  let nameRange = Range(m.range(at: 3), in: html) else { continue }
            let name = String(html[nameRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let path = String(html[hrefRange])
            let avatar = String(html[imgRange])
            results.append(ProfileResult(id: path, name: name, kind: .channels,
                                         avatarURL: avatar, videoCountText: nil, viewsText: nil, path: path))
        }
        return results
    }
}