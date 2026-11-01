import SwiftUI

struct LibraryView: View {
    var initialSegment: LibrarySegment = .favorites
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var playback: PlaybackManager
    @EnvironmentObject private var downloads: DownloadManager
    @State private var segment: LibrarySegment = .favorites
    @State private var confirmClearHistory = false
    @State private var confirmClearDownloads = false
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        VStack(spacing: 0) {
            segmentPicker
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    switch segment {
                    case .favorites: favoritesContent
                    case .models: modelsContent
                    case .history: historyContent
                    case .downloads: downloadsContent
                    case .albums: albumsContent
                    }
                }.padding(.vertical, 16).padding(.bottom, 24)
            }
            .refreshable { }
        }
        .navigationTitle("Library")
        .navigationBarTitleDisplayMode(.large)
        .onAppear { segment = initialSegment }
        .navigationDestination(for: Video.self) { VideoDetailView(video: $0, queue: state.favorites) }
        .navigationDestination(for: ModelRef.self) { ModelView(model: $0) }
        .navigationDestination(for: SavedAlbum.self) { SavedAlbumDetailView(album: $0) }
        .confirmationDialog("Clear watch history?", isPresented: $confirmClearHistory, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { state.clearHistory() }
        } message: { Text("This removes saved watch positions and completed items from this device.") }
        .confirmationDialog("Remove all downloads?", isPresented: $confirmClearDownloads, titleVisibility: .visible) {
            Button("Remove All", role: .destructive) { downloads.removeAll() }
        }
    }

    private var segmentPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LibrarySegment.allCases) { item in
                    Button { withAnimation(.snappy(duration: 0.2)) { segment = item } } label: {
                        Label(item.title, systemImage: item.symbol).font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 13).padding(.vertical, 9)
                            .background(segment == item ? Color.accentColor : AppPalette.card, in: Capsule())
                            .foregroundStyle(segment == item ? .white : .primary)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
    }

    @ViewBuilder private var favoritesContent: some View {
        if state.favorites.isEmpty { EmptyStateView(symbol: "heart", title: "No favorites yet", message: "Save a video to find it here.") }
        else {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(state.favorites) { video in
                    NavigationLink(value: video) {
                        VideoCard(video: video, onFavorite: { state.toggleFavorite(video) }, isFavorite: true)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 16)
        }
    }

    @ViewBuilder private var modelsContent: some View {
        if state.favoriteModels.isEmpty { EmptyStateView(symbol: "person.2", title: "No saved people", message: "Follow a profile to keep it in your library.") }
        else {
            ForEach(state.favoriteModels) { model in
                HStack(spacing: 12) {
                    NavigationLink(value: model) {
                        HStack(spacing: 12) { ModelAvatar(model: model, size: 54); VStack(alignment: .leading) { Text(model.name).font(.subheadline.bold()).foregroundStyle(.primary); Text("Open profile").font(.caption).foregroundStyle(.secondary) } }
                    }.buttonStyle(.plain)
                    Spacer()
                    Button { state.toggleFavoriteModel(model) } label: { Image(systemName: "heart.fill").foregroundStyle(.red).padding(10) }
                }.padding(.horizontal, 18).padding(.vertical, 5)
            }
        }
    }

    @ViewBuilder private var historyContent: some View {
        HStack {
            Text("Recently watched").font(.headline)
            Spacer()
            if !state.history.isEmpty { Button("Clear") { confirmClearHistory = true }.font(.subheadline) }
        }.padding(.horizontal, 18)
        if state.history.isEmpty { EmptyStateView(symbol: "clock", title: "Nothing watched yet", message: "Your viewing history will appear here.") }
        else {
            ForEach(state.history) { entry in
                HStack(spacing: 12) {
                    Button {
                        Task { await playback.play(entry.video, queue: state.history.map(\.video), startAt: entry.position) }
                    } label: {
                        HStack(spacing: 12) {
                            VideoArtwork(url: entry.video.thumbnailURL).frame(width: 124)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(entry.video.title).font(.subheadline.weight(.semibold)).lineLimit(2).foregroundStyle(.primary)
                                Text("\(Int(entry.position / 60)) min watched").font(.caption).foregroundStyle(.secondary)
                                ProgressView(value: min(1, entry.position / max(1, entry.duration))).tint(.accentColor)
                            }
                        }
                    }.buttonStyle(.plain)
                    Spacer(minLength: 0)
                    Button(role: .destructive) { state.removeHistory(entry.video.id) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                }.padding(.horizontal, 16).padding(.vertical, 4)
            }
        }
    }

    @ViewBuilder private var downloadsContent: some View {
        HStack {
            Text("Downloads · \(downloads.completedCount) ready").font(.headline)
            Spacer()
            if !downloads.records.isEmpty { Button("Remove all", role: .destructive) { confirmClearDownloads = true }.font(.caption) }
        }.padding(.horizontal, 18)
        if downloads.records.isEmpty { EmptyStateView(symbol: "arrow.down.circle", title: "No downloads", message: "Downloaded videos will be available offline here.") }
        else {
            ForEach(downloads.records) { record in
                DownloadRow(record: record)
                    .environmentObject(downloads)
                    .environmentObject(state)
                    .padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder private var albumsContent: some View {
        if state.savedAlbums.isEmpty { EmptyStateView(symbol: "photo.on.rectangle", title: "No saved albums", message: "Save a photo album to view it offline.") }
        else {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(state.savedAlbums) { album in
                    NavigationLink(value: album) {
                        VStack(alignment: .leading, spacing: 7) {
                            let first = album.photos.first.map { LocalPersistence.documentsDirectory.appendingPathComponent(album.directoryName).appendingPathComponent($0.fileName) }
                            if let first, let image = UIImage(contentsOfFile: first.path) {
                                Image(uiImage: image).resizable().scaledToFill().frame(height: 150).frame(maxWidth: .infinity).clipped().clipShape(RoundedRectangle(cornerRadius: 12))
                            } else { VideoArtwork(url: nil, aspectRatio: 1.1) }
                            Text(album.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
                            Text("\(album.photos.count) photos").font(.caption).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 16)
        }
    }
}

private struct DownloadRow: View {
    let record: DownloadRecord
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var playback: PlaybackManager
    @State private var saveError: String?

    var body: some View {
        HStack(spacing: 12) {
            VideoArtwork(url: record.video.thumbnailURL).frame(width: 112)
            VStack(alignment: .leading, spacing: 5) {
                Text(record.video.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text(statusText).font(.caption).foregroundStyle(.secondary)
                if record.status == .downloading || record.status == .queued { ProgressView(value: record.progress) }
                if let message = record.errorMessage { Text(message).font(.caption2).foregroundStyle(.red).lineLimit(2) }
                HStack(spacing: 15) {
                    if record.status == .done, let url = downloads.shareURL(record.id) {
                        Button { playback.playLocal(record.video, fileURL: url, queue: downloads.records.filter { $0.status == .done }.map(\.video)) } label: { Label("Play", systemImage: "play.fill") }
                        ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                        Button { Task { do { try await downloads.saveToPhotos(record.id); state.showToast("Saved to Photos") } catch { saveError = error.localizedDescription } } } label: { Label("Photos", systemImage: "photo") }
                    } else if record.status == .paused || record.status == .failed {
                        Button { downloads.resume(record.id) } label: { Label("Resume", systemImage: "arrow.clockwise") }
                    } else if record.status == .downloading {
                        Button { downloads.pause(record.id) } label: { Label("Pause", systemImage: "pause") }
                    }
                    Button(role: .destructive) { downloads.remove(record.id) } label: { Image(systemName: "trash") }
                }.font(.caption.weight(.semibold)).buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .alert("Could not save", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("OK") { saveError = nil }
        } message: { Text(saveError ?? "") }
    }

    private var statusText: String {
        switch record.status {
        case .queued: "Queued"
        case .downloading: "Downloading"
        case .done: "Available offline"
        case .failed: "Failed"
        case .paused: "Paused"
        }
    }
}
