import Foundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    @Published var selectedTab: AppTab = .home
    @Published var videos: [Video] = []
    @Published var featuredVideo: Video?
    @Published var categories: [String] = ["All"]
    @Published var selectedCategory = "All"
    @Published var isLoading = false
    @Published var hasMore = true
    @Published var homeError: String?
    @Published var reels: [ReelItem] = []
    @Published var isLoadingReels = false
    @Published var reelError: String?
    @Published private(set) var favorites: [Video]
    @Published private(set) var favoriteModels: [ModelRef]
    @Published private(set) var history: [HistoryEntry]
    @Published private(set) var savedAlbums: [SavedAlbum]
    @Published private(set) var completedVideoIDs: Set<String>
    @Published private(set) var playbackPositions: [String: Double]
    @Published private(set) var reelFavoriteIDs: Set<String>
    @Published private(set) var searchHistory: [String]
    @Published var toastMessage: String?

    let settings: AppSettings
    var catalog: CatalogService
    private var page = 0
    private var emptyPages = 0
    private var generation = 0
    private var loadingTask: Task<Void, Never>?
    private var reelOffset = 0
    private var categoriesLoaded = false
    private var lastProgressSave: [String: Date] = [:]
    private let pageSize = 12
    private let homeCache = OfflineCache<[Video]>(folderName: "home-listings")

    init(settings: AppSettings = AppSettings(), catalog: CatalogService? = nil) {
        self.settings = settings
        self.catalog = catalog ?? URLSessionCatalogService(
            baseURLString: UserDefaults.standard.string(forKey: "catalog_base_url")
        )
        favorites = LocalPersistence.load([Video].self, forKey: "favorites_v1", default: [])
        favoriteModels = LocalPersistence.load([ModelRef].self, forKey: "favorite_models_v1", default: [])
        history = LocalPersistence.load([HistoryEntry].self, forKey: "history_v1", default: [])
        savedAlbums = LocalPersistence.load([SavedAlbum].self, forKey: "photo_albums_v1", default: [])
        completedVideoIDs = Set(LocalPersistence.load([String].self, forKey: "completed_v1", default: []))
        playbackPositions = LocalPersistence.load([String: Double].self, forKey: "progress_v1", default: [:])
        reelFavoriteIDs = Set(LocalPersistence.load([String].self, forKey: "reel_favorites_v1", default: []))
        searchHistory = LocalPersistence.load([String].self, forKey: "search_history_v1", default: [])
        categories = ["All"] + (catalog?.categories ?? [])
    }

    func configureCatalog(_ rawValue: String) throws {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "https",
              url.host != nil, url.user == nil, url.password == nil else {
            throw CatalogServiceError.invalidURL
        }
        UserDefaults.standard.set(trimmed, forKey: "catalog_base_url")
        catalog = URLSessionCatalogService(baseURLString: trimmed)
        categories = ["All"] + catalog.categories
        categoriesLoaded = false
        resetHome()
    }

    func catalogBaseURL() -> String {
        UserDefaults.standard.string(forKey: "catalog_base_url")
        ?? (Bundle.main.object(forInfoDictionaryKey: "CATALOG_BASE_URL") as? String ?? "")
    }

    func resetHome() {
        loadingTask?.cancel()
        generation += 1
        page = 0; emptyPages = 0; hasMore = true
        videos = []; featuredVideo = nil; homeError = nil
    }

    func loadHome(reset: Bool = false) async {
        if reset { resetHome() }
        guard !isLoading, hasMore else { return }
        let requestedGeneration = generation
        let requestedPage = page
        isLoading = true
        homeError = nil
        let cacheKey = "home|\(selectedCategory)|\(requestedPage)"
        if requestedPage == 0, videos.isEmpty, let cached = homeCache.read(cacheKey) {
            videos = cached
            featuredVideo = videos.first
            page = 1
        }
        do {
            async let categoryTask: [String]? = (requestedPage == 0 && !categoriesLoaded)
                ? (try? await catalog.fetchCategories()) : nil
            let result = try await catalog.fetchVideos(
                page: requestedPage, pageSize: pageSize,
                category: selectedCategory == "All" ? nil : selectedCategory
            )
            guard requestedGeneration == generation else { return }
            if let loadedCategories = await categoryTask {
                categoriesLoaded = true
                var seenCategories = Set<String>()
                categories = ["All"] + loadedCategories.filter { seenCategories.insert($0).inserted }
            } else if !catalog.categories.isEmpty {
                categories = ["All"] + catalog.categories
                categoriesLoaded = true
            }
            homeCache.write(result.map { $0.withoutStream() }, key: cacheKey)
            apply(result, requestedPage: requestedPage)
        } catch {
            guard requestedGeneration == generation else { return }
            if videos.isEmpty { homeError = error.localizedDescription }
            isLoading = false
        }
    }

    private func apply(_ result: [Video], requestedPage: Int) {
        var seen = Set(videos.map(\.id))
        let fresh = result.filter { seen.insert($0.id).inserted }
        videos.append(contentsOf: fresh)
        featuredVideo = videos.first
        page = requestedPage + 1
        emptyPages = fresh.isEmpty ? emptyPages + 1 : 0
        hasMore = !result.isEmpty && emptyPages < 3
        isLoading = false
    }

    func selectCategory(_ category: String) async {
        guard selectedCategory != category else { return }
        selectedCategory = category
        await loadHome(reset: true)
    }

    func refreshHome() async { await loadHome(reset: true) }

    func loadReels(reset: Bool = false) async {
        guard !isLoadingReels else { return }
        if reset { reels = []; reelOffset = 0; reelError = nil }
        isLoadingReels = true
        do {
            let batch = try await catalog.fetchReels(offset: reelOffset, count: 12)
            var seen = Set(reels.map(\.id))
            reels.append(contentsOf: batch.filter { seen.insert($0.id).inserted })
            reelOffset += batch.count
            reelError = nil
        } catch { reelError = error.localizedDescription }
        isLoadingReels = false
    }

    /// Reels keep a small history window in memory; older pages are discarded as the viewer advances.
    func trimReels(around activeID: String) {
        guard reels.count >= 48,
              let activeIndex = reels.firstIndex(where: { $0.id == activeID }),
              activeIndex > 12 else { return }
        reels.removeFirst(activeIndex - 12)
        if reels.count > 96 { reels.removeLast(reels.count - 96) }
    }

    func toggleFavorite(_ video: Video) {
        if let index = favorites.firstIndex(where: { $0.id == video.id }) {
            favorites.remove(at: index)
        } else {
            favorites.insert(video.withoutStream(), at: 0)
            if favorites.count > 300 { favorites.removeLast(favorites.count - 300) }
        }
        LocalPersistence.data(forKey: "favorites_v1", value: favorites)
        settings.haptic(.light)
        WidgetSync.reload()
    }

    func isFavorite(_ id: String) -> Bool { favorites.contains { $0.id == id } }

    func toggleFavoriteModel(_ model: ModelRef) {
        if let index = favoriteModels.firstIndex(where: { $0.url == model.url }) {
            favoriteModels.remove(at: index)
        } else {
            favoriteModels.insert(model, at: 0)
            if favoriteModels.count > 100 { favoriteModels.removeLast() }
        }
        LocalPersistence.data(forKey: "favorite_models_v1", value: favoriteModels)
        WidgetSync.reload()
    }

    func isFavoriteModel(_ url: String) -> Bool { favoriteModels.contains { $0.url == url } }

    func toggleReelFavorite(_ id: String) {
        if reelFavoriteIDs.contains(id) { reelFavoriteIDs.remove(id) }
        else { reelFavoriteIDs.insert(id) }
        LocalPersistence.data(forKey: "reel_favorites_v1", value: Array(reelFavoriteIDs))
        settings.haptic(.light)
        WidgetSync.reload()
    }

    /// Double-tap likes are additive: they never remove an existing like.
    @discardableResult
    func likeReel(_ id: String) -> Bool {
        guard !reelFavoriteIDs.contains(id) else { return false }
        reelFavoriteIDs.insert(id)
        LocalPersistence.data(forKey: "reel_favorites_v1", value: Array(reelFavoriteIDs))
        settings.haptic(.medium)
        WidgetSync.reload()
        return true
    }

    func isReelFavorite(_ id: String) -> Bool { reelFavoriteIDs.contains(id) }

    func recordPlayback(_ video: Video, position: Double, duration: Double) {
        guard duration > 0, position.isFinite else { return }
        let now = Date()
        let completed = position >= duration - 20
        if position > 15, !completed {
            playbackPositions[video.id] = position
            completedVideoIDs.remove(video.id)
            history.removeAll { $0.video.id == video.id }
            history.insert(HistoryEntry(video: video.withoutStream(), playedAt: now, position: position, duration: duration), at: 0)
        } else if completed {
            playbackPositions[video.id] = nil
            completedVideoIDs.insert(video.id)
            history.removeAll { $0.video.id == video.id }
        } else {
            return
        }
        if history.count > 200 { history.removeLast(history.count - 200) }
        // AVPlayer reports time frequently; persist progress at a bounded cadence
        // instead of writing UserDefaults on every time-observer callback.
        let shouldPersist = completed || now.timeIntervalSince(lastProgressSave[video.id] ?? .distantPast) >= 4
        guard shouldPersist else { return }
        lastProgressSave[video.id] = now
        LocalPersistence.data(forKey: "history_v1", value: history)
        LocalPersistence.data(forKey: "progress_v1", value: playbackPositions)
        LocalPersistence.data(forKey: "completed_v1", value: Array(completedVideoIDs))
    }

    func resumePosition(for id: String) -> Double? { playbackPositions[id] }
    func clearProgress(for id: String) {
        playbackPositions[id] = nil
        LocalPersistence.data(forKey: "progress_v1", value: playbackPositions)
    }
    func isCompleted(_ id: String) -> Bool { completedVideoIDs.contains(id) }

    func addSearchTerm(_ term: String) {
        let value = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        searchHistory.removeAll { $0.caseInsensitiveCompare(value) == .orderedSame }
        searchHistory.insert(value, at: 0)
        if searchHistory.count > 30 { searchHistory.removeLast(searchHistory.count - 30) }
        LocalPersistence.data(forKey: "search_history_v1", value: searchHistory)
    }

    func clearSearchHistory() {
        searchHistory = []
        LocalPersistence.data(forKey: "search_history_v1", value: searchHistory)
    }

    func addSavedAlbum(_ album: SavedAlbum) {
        savedAlbums.removeAll { $0.id == album.id }
        savedAlbums.insert(album, at: 0)
        if savedAlbums.count > 40 { savedAlbums.removeLast(savedAlbums.count - 40) }
        LocalPersistence.data(forKey: "photo_albums_v1", value: savedAlbums)
    }

    func updateSavedAlbum(_ album: SavedAlbum) {
        guard let index = savedAlbums.firstIndex(where: { $0.id == album.id }) else { return }
        savedAlbums[index] = album
        LocalPersistence.data(forKey: "photo_albums_v1", value: savedAlbums)
    }

    func removeSavedAlbum(_ id: String) {
        if let album = savedAlbums.first(where: { $0.id == id }) {
            let folder = LocalPersistence.documentsDirectory.appendingPathComponent(album.directoryName)
            try? FileManager.default.removeItem(at: folder)
        }
        savedAlbums.removeAll { $0.id == id }
        LocalPersistence.data(forKey: "photo_albums_v1", value: savedAlbums)
    }

    func removeHistory(_ id: String) {
        history.removeAll { $0.video.id == id }
        LocalPersistence.data(forKey: "history_v1", value: history)
    }

    func clearHistory() {
        history = []; playbackPositions = [:]; completedVideoIDs = []
        LocalPersistence.data(forKey: "history_v1", value: history)
        LocalPersistence.data(forKey: "progress_v1", value: playbackPositions)
        LocalPersistence.data(forKey: "completed_v1", value: Array(completedVideoIDs))
    }

    func showToast(_ message: String) {
        toastMessage = message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            if toastMessage == message { toastMessage = nil }
        }
    }
}
