//
//  Video.swift
//  unusable_app
//
//  V28: Clean models - zero external dependencies
//

import Foundation

struct Video: Codable, Identifiable {
    let video_id: String
    let title: String?
    let duration: String?
    let views: Int?
    let rating: Double?
    let ratings: Int?
    let publish_date: String?
    let thumb: String?
    let default_thumb: String?
    let thumbs: [Thumb]?
    let tags: [Tag]?
    let pornstars: [Pornstar]?
    let categories: [Category]?
    let url: String?
    let segment: String?

    var id: String { video_id }
    var videoID: String { video_id }
}

struct VideosResponseModel: Codable {
    let videos: [Video]
}

struct VideoResult: Codable {
    let video: Video
}

struct Thumb: Codable {
    let size: String?
    let width: String?
    let height: String?
    let src: String?
}

struct Tag: Codable {
    let tag_name: String
}

struct Pornstar: Codable {
    let pornstar_name: String
}

struct Category: Codable {
    let category: String
}

struct ProfileResult: Identifiable, Codable {
    let id: String
    let name: String
    let kind: ProfileKind
    let avatarURL: String?
    let videoCountText: String?
    let viewsText: String?
    let path: String
}

enum ProfileKind: String, Codable, CaseIterable {
    case pornstars = "Stars"
    case models = "Modèles"
    case channels = "Chaînes"

    var label: String { rawValue }
    var systemImage: String {
        switch self {
        case .pornstars: return "person.fill"
        case .models: return "person.2.fill"
        case .channels: return "tv.fill"
        }
    }
}

struct AccountPlaylist: Identifiable {
    let id: String
    let title: String
    let thumbURL: String?
    let videoCount: Int
    let url: String
}

enum AccountSection {
    case favorites
    case history
    case playlists
    case subscriptions

    func path(username: String, page: Int) -> String {
        switch self {
        case .favorites: return "users/\(username)/videos/favorites?page=\(page)"
        case .history: return "users/\(username)/videos/recent?page=\(page)"
        case .playlists: return "users/\(username)/playlists?page=\(page)"
        case .subscriptions: return "users/\(username)/subscriptions?page=\(page)"
        }
    }
}

struct SearchFilters {
    var category: String?
    var categoryLabel: String?
    var sort: VideoSort = .relevant
    var minimumRating: Int = 0
    var minimumDurationMinutes: Int = 0
    var onlyHD: Bool = false
}

enum VideoSort: String, CaseIterable {
    case relevant = "Pertinence"
    case views = "Vues"
    case rating = "Note"
    case newest = "Plus récent"
    case longest = "Plus long"

    var label: String { rawValue }
}

struct TrendingSection {
    enum Kind { case hot, mostViewed, topAmateurs, topChannels, recentlyFeatured }
    let title: String
    let videos: [Video]
    let kind: Kind
}

struct SearchSuggestions: Codable {
    var queries: [String] = []
    var albums: [String] = []
    var pornstars: [SearchSuggestionProfile] = []
    var models: [SearchSuggestionProfile] = []
    var channels: [SearchSuggestionChannel] = []
    var gifs: [String] = []
    var categorySuggestion: [String] = []
    var popularSearches: [String] = []
    var isDdBannedWord: String? = nil
    var experimentId: String? = nil

    private enum CodingKeys: String, CodingKey {
        case queries, albums, pornstars, models, channels, gifs
        case categorySuggestion, popularSearches, isDdBannedWord, experimentId
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        queries = (try? c.decodeIfPresent([String].self, forKey: .queries)) ?? []
        albums = (try? c.decodeIfPresent([String].self, forKey: .albums)) ?? []
        pornstars = (try? c.decodeIfPresent([SearchSuggestionProfile].self, forKey: .pornstars)) ?? []
        models = (try? c.decodeIfPresent([SearchSuggestionProfile].self, forKey: .models)) ?? []
        channels = (try? c.decodeIfPresent([SearchSuggestionChannel].self, forKey: .channels)) ?? []
        gifs = (try? c.decodeIfPresent([String].self, forKey: .gifs)) ?? []
        categorySuggestion = (try? c.decodeIfPresent([String].self, forKey: .categorySuggestion)) ?? []
        popularSearches = (try? c.decodeIfPresent([String].self, forKey: .popularSearches)) ?? []
        isDdBannedWord = try? c.decodeIfPresent(String.self, forKey: .isDdBannedWord)
        experimentId = try? c.decodeIfPresent(String.self, forKey: .experimentId)
    }
}

struct SearchSuggestionProfile: Codable {
    let slug: String
    let name: String
    let rank: Int?
    let id: Int?
}

struct SearchSuggestionChannel: Codable {
    let slug: String
    let name: String
    let rank: Int?
    let id: Int?
}
