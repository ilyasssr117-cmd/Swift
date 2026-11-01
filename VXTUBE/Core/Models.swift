import Foundation

struct StreamQuality: Codable, Hashable, Identifiable {
    var id: Int { height }
    let height: Int
    let url: String
}

struct Video: Codable, Identifiable, Hashable {
    let id: String
    var title: String
    var streamURL: String?
    var description: String
    var thumbnailURL: String?
    var duration: String
    var views: String
    var likes: String
    var date: String
    var category: String
    var pageURL: String?
    var previewURL: String?
    var qualities: [StreamQuality]
    var progress: Double?

    enum CodingKeys: String, CodingKey {
        case id, title, description, duration, views, likes, date, category, progress
        case streamURL = "streamUrl"
        case thumbnailURL = "thumbnailUrl"
        case pageURL = "pageUrl"
        case previewURL = "previewUrl"
        case qualities
    }

    init(id: String, title: String, streamURL: String? = nil, description: String = "",
         thumbnailURL: String? = nil, duration: String = "", views: String = "",
         likes: String = "", date: String = "", category: String = "Featured",
         pageURL: String? = nil, previewURL: String? = nil,
         qualities: [StreamQuality] = [], progress: Double? = nil) {
        self.id = id; self.title = title; self.streamURL = streamURL
        self.description = description; self.thumbnailURL = thumbnailURL
        self.duration = duration; self.views = views; self.likes = likes
        self.date = date; self.category = category; self.pageURL = pageURL
        self.previewURL = previewURL; self.qualities = qualities; self.progress = progress
    }

    var safeStreamURL: URL? { Self.safeURL(streamURL) }
    var safeThumbnailURL: URL? { Self.safeURL(thumbnailURL) }
    var safePageURL: URL? { Self.safeURL(pageURL) }

    func stream(for preferredHeight: Int) -> String? {
        guard preferredHeight > 0, qualities.count > 1 else { return streamURL }
        return qualities.filter { $0.height <= preferredHeight }.max(by: { $0.height < $1.height })?.url
            ?? qualities.min(by: { $0.height < $1.height })?.url
            ?? streamURL
    }

    func withoutStream() -> Video {
        var copy = self
        copy.streamURL = nil
        copy.qualities = []
        return copy
    }

    static func safeURL(_ raw: String?) -> URL? {
        guard let raw, raw.count <= 8192,
              let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              url.host != nil, url.user == nil, url.password == nil else { return nil }
        return url
    }
}

struct ModelRef: Codable, Identifiable, Hashable {
    var id: String { url }
    let name: String
    let url: String
    var imageURL: String?
    var safeImageURL: URL? { Video.safeURL(imageURL) }
}

struct ModelProfile: Codable, Hashable {
    let name: String
    var imageURL: String?
    var description: String?
}

struct AlbumRef: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let url: String
    var thumbnailURL: String?
    var modelName: String?
    var photoCount: Int?
    var safeThumbnailURL: URL? { Video.safeURL(thumbnailURL) }
}

struct AlbumPhoto: Codable, Identifiable, Hashable {
    let id: String
    let thumbURL: String
    let fullURL: String
    var safeThumbURL: URL? { Video.safeURL(thumbURL) }
    var safeFullURL: URL? { Video.safeURL(fullURL) }
}

struct PeopleSearchResult: Codable {
    var models: [ModelRef] = []
    var albums: [AlbumRef] = []
    var isEmpty: Bool { models.isEmpty && albums.isEmpty }
}

struct ReelItem: Codable, Identifiable, Hashable {
    let id: String
    var videoURL: String
    var fallbackURL: String?
    var downloadURL: String?
    var title: String
    var thumbURL: String?
    var avatarURL: String?
    var author: String
    var views: Int
    var likes: Int
    var durationSeconds: Int
    var tags: [String]

    var safeVideoURL: URL? { Video.safeURL(videoURL) ?? Video.safeURL(fallbackURL) }
    var safeThumbURL: URL? { Video.safeURL(thumbURL) }
    var asVideo: Video {
        Video(id: id, title: title.isEmpty ? "Video" : title,
              streamURL: downloadURL ?? videoURL, thumbnailURL: thumbURL,
              views: NumberFormatter.localizedString(from: NSNumber(value: views), number: .decimal),
              likes: NumberFormatter.localizedString(from: NSNumber(value: likes), number: .decimal),
              duration: durationSeconds > 0 ? "\(durationSeconds)s" : "")
    }
}

struct HistoryEntry: Codable, Identifiable, Hashable {
    var id: String { video.id }
    let video: Video
    var playedAt: Date
    var position: Double
    var duration: Double
}

struct SavedPhoto: Codable, Identifiable, Hashable {
    let id: String
    let fileName: String
    var remoteURL: String?
}

struct SavedAlbum: Codable, Identifiable, Hashable {
    let id: String
    var title: String
    var sourceURL: String
    var modelName: String?
    var directoryName: String
    var photos: [SavedPhoto]
    var savedAt: Date
}

struct DownloadRecord: Codable, Identifiable, Hashable {
    let id: String
    var video: Video
    var fileName: String?
    var status: DownloadStatus
    var progress: Double
    var errorMessage: String?
    var addedAt: Date

    enum DownloadStatus: String, Codable { case queued, downloading, done, failed, paused }
}

enum AppTab: String, CaseIterable, Identifiable {
    case home, reels, library, settings
    var id: String { rawValue }
    var title: String {
        switch self { case .home: "Home"; case .reels: "Reels"; case .library: "Library"; case .settings: "Settings" }
    }
    var symbol: String {
        switch self { case .home: "house"; case .reels: "play.rectangle.on.rectangle"; case .library: "square.stack"; case .settings: "gearshape" }
    }
}

enum LibrarySegment: String, CaseIterable, Identifiable {
    case favorites, models, history, downloads, albums
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self { case .favorites: "heart"; case .models: "person.2"; case .history: "clock"; case .downloads: "arrow.down.circle"; case .albums: "photo.on.rectangle" }
    }
}

enum SearchScope: String, CaseIterable, Identifiable {
    case videos, people, albums
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum SearchSort: String, CaseIterable, Identifiable {
    case relevance, newest, popular, duration
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum AppThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}
