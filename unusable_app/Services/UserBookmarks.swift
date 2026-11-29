//
//  UserBookmarks.swift
//  unusable_app
//
//  V28: Local video bookmarks - zero dependencies
//

import Foundation

final class UserBookmarks {
    static let shared = UserBookmarks()
    private init() {}
    
    private let videoKey = "savedVideos"
    private let starKey = "savedStars"
    
    func saveVideoToBookmark(video: Video) {
        var videos = getSavedVideos()
        if !videos.contains(where: { $0.videoID == video.videoID }) {
            videos.append(video)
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