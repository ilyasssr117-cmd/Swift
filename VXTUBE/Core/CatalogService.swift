import Foundation

protocol CatalogService {
    var categories: [String] { get }
    func fetchCategories() async throws -> [String]
    func fetchVideos(page: Int, pageSize: Int, category: String?) async throws -> [Video]
    func searchVideos(query: String, page: Int, pageSize: Int, sort: SearchSort) async throws -> [Video]
    func searchPeople(_ query: String) async throws -> PeopleSearchResult
    func fetchReels(offset: Int, count: Int) async throws -> [ReelItem]
    func fetchModelProfile(_ model: ModelRef) async throws -> ModelProfile
    func fetchRelated(_ video: Video, limit: Int) async throws -> [Video]
    func resolvePlayback(_ video: Video, refresh: Bool) async throws -> Video
    func fetchVideoModels(_ video: Video) async throws -> [ModelRef]
    func fetchModelVideos(_ model: ModelRef, page: Int) async throws -> [Video]
    func fetchModelAlbums(_ model: ModelRef, page: Int) async throws -> [AlbumRef]
    func fetchAllAlbums(page: Int) async throws -> [AlbumRef]
    func fetchAlbumPhotos(_ album: AlbumRef, offset: Int) async throws -> [AlbumPhoto]
}

enum CatalogServiceError: LocalizedError {
    case sourceNotConfigured
    case invalidURL
    case badResponse
    case server(Int)
    case invalidPlayback

    var errorDescription: String? {
        switch self {
        case .sourceNotConfigured: "Connect a supported video catalog in Settings to load online content."
        case .invalidURL: "The catalog URL is invalid."
        case .badResponse: "The catalog returned data in an unsupported format."
        case .server(let code): "The catalog returned an error (\(code))."
        case .invalidPlayback: "No playable video stream was provided."
        }
    }
}

/// Generic JSON adapter. The supplied Flutter archive uses source-specific HTML/API
/// providers; this native port deliberately keeps that provider out of the app and
/// exposes a documented JSON contract for a lawful, age-appropriate catalog.
final class URLSessionCatalogService: CatalogService {
    private let session: URLSession
    private let baseURL: URL?
    private let decoder = JSONDecoder.app
    let categories: [String]

    init(baseURLString: String? = nil, categories: [String] = []) {
        let configured = baseURLString ?? (Bundle.main.object(forInfoDictionaryKey: "CATALOG_BASE_URL") as? String)
        if let configured, let url = URL(string: configured),
           url.scheme?.lowercased() == "https",
           url.host != nil, url.user == nil, url.password == nil {
            baseURL = url
        } else {
            baseURL = nil
        }
        self.categories = categories
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 35
        configuration.requestCachePolicy = .useProtocolCachePolicy
        session = URLSession(configuration: configuration)
    }

    private func pathComponent(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private func makeURL(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        guard let baseURL else { throw CatalogServiceError.sourceNotConfigured }
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let url = baseURL.appending(path: trimmed)
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw CatalogServiceError.invalidURL
        }
        components.queryItems = query.isEmpty ? nil : query
        guard let result = components.url else { throw CatalogServiceError.invalidURL }
        return result
    }

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], as type: T.Type = T.self) async throws -> T {
        let url = try makeURL(path, query: query)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("VXTUBE-Native/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw CatalogServiceError.badResponse }
        guard (200..<300).contains(response.statusCode) else { throw CatalogServiceError.server(response.statusCode) }
        do { return try decoder.decode(type, from: data) }
        catch { throw CatalogServiceError.badResponse }
    }

    private func list<T: Decodable>(_ path: String, query: [URLQueryItem] = [], as type: T.Type = T.self) async throws -> [T] {
        let url = try makeURL(path, query: query)
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("VXTUBE-Native/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw CatalogServiceError.badResponse }
        guard (200..<300).contains(response.statusCode) else { throw CatalogServiceError.server(response.statusCode) }
        if let direct = try? decoder.decode([T].self, from: data) { return direct }
        if let envelope = try? decoder.decode(ListEnvelope<T>.self, from: data) { return envelope.items }
        throw CatalogServiceError.badResponse
    }

    func fetchCategories() async throws -> [String] {
        try await list("categories", as: String.self)
    }

    func fetchVideos(page: Int, pageSize: Int, category: String?) async throws -> [Video] {
        var query = [URLQueryItem(name: "page", value: "\(page)"), URLQueryItem(name: "limit", value: "\(pageSize)")]
        if let category, category != "All" { query.append(URLQueryItem(name: "category", value: category)) }
        return try await list("videos", query: query, as: Video.self)
    }

    func searchVideos(query: String, page: Int, pageSize: Int, sort: SearchSort) async throws -> [Video] {
        try await list("search/videos", query: [
            URLQueryItem(name: "q", value: query), URLQueryItem(name: "page", value: "\(page)"),
            URLQueryItem(name: "limit", value: "\(pageSize)"), URLQueryItem(name: "sort", value: sort.rawValue)
        ], as: Video.self)
    }

    func searchPeople(_ query: String) async throws -> PeopleSearchResult {
        try await get("search/people", query: [URLQueryItem(name: "q", value: query)], as: PeopleSearchResult.self)
    }

    func fetchReels(offset: Int, count: Int) async throws -> [ReelItem] {
        try await list("reels", query: [URLQueryItem(name: "offset", value: "\(offset)"), URLQueryItem(name: "limit", value: "\(count)")], as: ReelItem.self)
    }

    func fetchModelProfile(_ model: ModelRef) async throws -> ModelProfile {
        try await get("models/profile", query: [URLQueryItem(name: "url", value: model.url)], as: ModelProfile.self)
    }

    func fetchRelated(_ video: Video, limit: Int) async throws -> [Video] {
        try await list("videos/\(pathComponent(video.id))/related", query: [URLQueryItem(name: "limit", value: "\(limit)")], as: Video.self)
    }

    func resolvePlayback(_ video: Video, refresh: Bool) async throws -> Video {
        if !refresh, video.safeStreamURL != nil { return video }
        let result: PlaybackResponse = try await get("videos/\(pathComponent(video.id))/playback", as: PlaybackResponse.self)
        guard Video.safeURL(result.streamURL) != nil else { throw CatalogServiceError.invalidPlayback }
        var copy = video
        copy.streamURL = result.streamURL
        if let qualities = result.qualities { copy.qualities = qualities }
        return copy
    }

    func fetchVideoModels(_ video: Video) async throws -> [ModelRef] {
        try await list("videos/\(pathComponent(video.id))/models", as: ModelRef.self)
    }

    func fetchModelVideos(_ model: ModelRef, page: Int) async throws -> [Video] {
        try await list("models/videos", query: [URLQueryItem(name: "url", value: model.url), URLQueryItem(name: "page", value: "\(page)")], as: Video.self)
    }

    func fetchModelAlbums(_ model: ModelRef, page: Int) async throws -> [AlbumRef] {
        try await list("models/albums", query: [URLQueryItem(name: "url", value: model.url), URLQueryItem(name: "page", value: "\(page)")], as: AlbumRef.self)
    }

    func fetchAllAlbums(page: Int) async throws -> [AlbumRef] {
        try await list("albums", query: [URLQueryItem(name: "page", value: "\(page)")], as: AlbumRef.self)
    }

    func fetchAlbumPhotos(_ album: AlbumRef, offset: Int) async throws -> [AlbumPhoto] {
        try await list("albums/\(pathComponent(album.id))/photos", query: [URLQueryItem(name: "offset", value: "\(offset)")], as: AlbumPhoto.self)
    }
}

private struct ListEnvelope<T: Decodable>: Decodable { let items: [T] }
private struct PlaybackResponse: Decodable { let streamURL: String; var qualities: [StreamQuality]? }
