//
//  UserBookmarks_V39.swift
//  unusable_app
//
//  V39: Local video bookmarks + strict launch-only watch history (`recordWatchedVideo`)
//  triggered ONLY when a video is actually played (never when merely opening its fiche).
//

import Foundation

extension Notification.Name {
    static let didUpdateWatchHistory = Notification.Name("didUpdateWatchHistory_V39")
}

final class UserBookmarks {
    static let shared = UserBookmarks()
    private init() {}

    private let videoKey = "savedVideos"
    private let starKey = "savedStars"
    private let historyKey = "watchedVideos_V39"
    private let maxHistoryCount = 250

    // MARK: - Bookmarks / Favorites

    func saveVideoToBookmark(video: Video) {
        var videos = getSavedVideos()
        if !videos.contains(where: { $0.videoID == video.videoID }) {
            videos.insert(video, at: 0)
            persist(videos)
        }
    }

    func removeVideoBookmark(video: Video) {
        var videos = getSavedVideos()
        videos.removeAll { $0.videoID == video.videoID }
        persist(videos)
    }

    func checkVideoBookmarksContain(_ video: Video) -> Bool {
        getSavedVideos().contains { $0.videoID == video.videoID }
    }

    func getSavedVideos() -> [Video] {
        guard let data = UserDefaults.standard.data(forKey: videoKey),
              let videos = try? JSONDecoder().decode([Video].self, from: data) else { return [] }
        return videos
    }

    private func persist(_ videos: [Video]) {
        if let data = try? JSONEncoder().encode(videos) {
            UserDefaults.standard.set(data, forKey: videoKey)
        }
    }

    // MARK: - Launch-Only Watch History

    func recordWatchedVideo(_ video: Video) {
        guard !video.videoID.isEmpty else { return }
        var list = getWatchedVideos()
        list.removeAll { $0.videoID == video.videoID }
        list.insert(video, at: 0)
        if list.count > maxHistoryCount {
            list = Array(list.prefix(maxHistoryCount))
        }
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .didUpdateWatchHistory, object: nil)
        }
    }

    func getWatchedVideos() -> [Video] {
        guard let data = UserDefaults.standard.data(forKey: historyKey),
              let videos = try? JSONDecoder().decode([Video].self, from: data) else { return [] }
        return videos
    }

    func clearWatchedVideos() {
        UserDefaults.standard.removeObject(forKey: historyKey)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .didUpdateWatchHistory, object: nil)
        }
    }

    // MARK: - Star Bookmarks

    func saveStarToBookmark(star: ProfileResult) {
        var stars = getSavedStars()
        if !stars.contains(where: { $0.id == star.id }) {
            stars.append(star)
            persistStars(stars)
        }
    }

    func removeStarBookmark(star: ProfileResult) {
        var stars = getSavedStars()
        stars.removeAll { $0.id == star.id }
        persistStars(stars)
    }

    func checkStarBookmarksContain(_ star: ProfileResult) -> Bool {
        getSavedStars().contains { $0.id == star.id }
    }

    func getSavedStars() -> [ProfileResult] {
        guard let data = UserDefaults.standard.data(forKey: starKey),
              let stars = try? JSONDecoder().decode([ProfileResult].self, from: data) else { return [] }
        return stars
    }

    private func persistStars(_ stars: [ProfileResult]) {
        if let data = try? JSONEncoder().encode(stars) {
            UserDefaults.standard.set(data, forKey: starKey)
        }
    }
}
