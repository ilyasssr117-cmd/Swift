import SwiftUI

struct ModelView: View {
    let model: ModelRef
    @EnvironmentObject private var state: AppState
    @State private var mode = ModelMode.videos
    @State private var profile: ModelProfile?
    @State private var videos: [Video] = []
    @State private var albums: [AlbumRef] = []
    @State private var videoPage = 0
    @State private var albumPage = 0
    @State private var isLoadingVideos = false
    @State private var isLoadingAlbums = false
    @State private var videoHasMore = true
    @State private var albumHasMore = true
    @State private var error: String?
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    enum ModelMode: String, CaseIterable { case videos = "Videos", photos = "Photos" }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                profileHeader
                Picker("Content", selection: $mode) {
                    ForEach(ModelMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).padding(.horizontal, 16)
                if mode == .videos { videoContent } else { albumContent }
            }.padding(.top, 8).padding(.bottom, 30)
        }
        .navigationTitle(profile?.name ?? model.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await refreshCurrentMode() }
        .task { await loadInitial() }
        .navigationDestination(for: Video.self) { VideoDetailView(video: $0, queue: videos) }
        .navigationDestination(for: AlbumRef.self) { AlbumView(album: $0, modelName: model.name) }
    }

    private var profileHeader: some View {
        VStack(spacing: 12) {
            ModelAvatar(model: model, size: 96)
            Text(profile?.name ?? model.name).font(.title2.bold())
            if let description = profile?.description, !description.isEmpty {
                Text(description).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 26)
            }
            HStack(spacing: 10) {
                Label("\(videos.count) videos", systemImage: "play.rectangle")
                Label("\(albums.count) albums", systemImage: "photo.on.rectangle")
            }.font(.caption).foregroundStyle(.secondary)
            Button { state.toggleFavoriteModel(model) } label: {
                Label(state.isFavoriteModel(model.url) ? "Following" : "Follow", systemImage: state.isFavoriteModel(model.url) ? "heart.fill" : "heart")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: 180).padding(.vertical, 9)
            }.buttonStyle(.borderedProminent)
        }.frame(maxWidth: .infinity).padding(.vertical, 16)
    }

    @ViewBuilder private var videoContent: some View {
        if videos.isEmpty && isLoadingVideos { ProgressView().frame(maxWidth: .infinity).padding(40) }
        else if videos.isEmpty, let error { ErrorBanner(message: error) { Task { await loadVideos(reset: true) } } }
        else if videos.isEmpty { EmptyStateView(symbol: "play.rectangle", title: "No videos", message: "No videos are currently available for this profile.") }
        else {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(videos) { video in
                    NavigationLink(value: video) {
                        VideoCard(video: video, onFavorite: { state.toggleFavorite(video) }, isFavorite: state.isFavorite(video.id))
                    }.buttonStyle(.plain)
                    .onAppear { if videos.suffix(5).contains(where: { $0.id == video.id }) { Task { await loadVideos() } } }
                }
            }.padding(.horizontal, 16)
            if isLoadingVideos { ProgressView().frame(maxWidth: .infinity).padding() }
        }
    }

    @ViewBuilder private var albumContent: some View {
        if albums.isEmpty && isLoadingAlbums { ProgressView().frame(maxWidth: .infinity).padding(40) }
        else if albums.isEmpty, let error { ErrorBanner(message: error) { Task { await loadAlbums(reset: true) } } }
        else if albums.isEmpty { EmptyStateView(symbol: "photo.on.rectangle", title: "No photo albums", message: "No photo albums are currently available for this profile.") }
        else {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(albums) { album in
                    NavigationLink(value: album) {
                        VStack(alignment: .leading, spacing: 7) {
                            VideoArtwork(url: album.thumbnailURL, aspectRatio: 1.15, radius: 13)
                            Text(album.title).font(.subheadline.weight(.semibold)).lineLimit(2).foregroundStyle(.primary)
                            Text("\(album.photoCount ?? 0) photos").font(.caption).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain)
                    .onAppear { if albums.suffix(5).contains(where: { $0.id == album.id }) { Task { await loadAlbums() } } }
                }
            }.padding(.horizontal, 16)
            if isLoadingAlbums { ProgressView().frame(maxWidth: .infinity).padding() }
        }
    }

    private func loadInitial() async {
        async let profileTask: Void = loadProfile()
        async let videosTask: Void = loadVideos(reset: true)
        async let albumsTask: Void = loadAlbums(reset: true)
        _ = await (profileTask, videosTask, albumsTask)
    }
    private func refreshCurrentMode() async {
        if mode == .videos { await loadVideos(reset: true) } else { await loadAlbums(reset: true) }
    }
    private func loadProfile() async { profile = try? await state.catalog.fetchModelProfile(model) }
    private func loadVideos(reset: Bool = false) async {
        guard !isLoadingVideos, reset || videoHasMore else { return }
        if reset { videos = []; videoPage = 0; videoHasMore = true }
        isLoadingVideos = true; error = nil
        do {
            let result = try await state.catalog.fetchModelVideos(model, page: videoPage)
            var seen = Set(videos.map(\.id))
            let fresh = result.filter { seen.insert($0.id).inserted }
            videos.append(contentsOf: fresh); videoPage += 1
            videoHasMore = !result.isEmpty && !fresh.isEmpty
        } catch { self.error = error.localizedDescription }
        isLoadingVideos = false
    }
    private func loadAlbums(reset: Bool = false) async {
        guard !isLoadingAlbums, reset || albumHasMore else { return }
        if reset { albums = []; albumPage = 0; albumHasMore = true }
        isLoadingAlbums = true; error = nil
        do {
            let result = try await state.catalog.fetchModelAlbums(model, page: albumPage)
            var seen = Set(albums.map(\.id))
            let fresh = result.filter { seen.insert($0.id).inserted }
            albums.append(contentsOf: fresh); albumPage += 1
            albumHasMore = !result.isEmpty && !fresh.isEmpty
        } catch { self.error = error.localizedDescription }
        isLoadingAlbums = false
    }
}
