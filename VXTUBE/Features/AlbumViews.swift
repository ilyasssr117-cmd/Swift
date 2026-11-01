import SwiftUI

struct AlbumView: View {
    let album: AlbumRef
    var modelName: String? = nil
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var photoAlbums: PhotoAlbumManager
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [AlbumPhoto] = []
    @State private var selectedIDs: Set<String> = []
    @State private var selectedPhoto: AlbumPhoto?
    @State private var isLoading = false
    @State private var hasMore = true
    @State private var page = 0
    @State private var error: String?
    @State private var selectionMode = false
    @State private var isSaving = false
    private let columns = [GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(photos) { photo in
                    Button {
                        if selectionMode {
                            if selectedIDs.contains(photo.id) { selectedIDs.remove(photo.id) }
                            else { selectedIDs.insert(photo.id) }
                        } else { selectedPhoto = photo }
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            AsyncImage(url: photo.safeThumbURL) { phase in
                                if let image = phase.image { image.resizable().scaledToFill() }
                                else { Color(uiColor: .tertiarySystemBackground).overlay { ProgressView() } }
                            }
                            .frame(height: 132).frame(maxWidth: .infinity).clipped()
                            if selectedIDs.contains(photo.id) {
                                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.white, Color.accentColor).padding(7)
                            }
                        }
                    }.buttonStyle(.plain)
                    .onLongPressGesture { selectionMode = true; selectedIDs.insert(photo.id) }
                    .onAppear { if photos.suffix(8).contains(where: { $0.id == photo.id }) { Task { await loadPhotos() } } }
                }
            }
            if isLoading { ProgressView().frame(maxWidth: .infinity).padding() }
            if let error, photos.isEmpty { ErrorBanner(message: error) { Task { await loadPhotos(reset: true) } } }
            if photos.isEmpty && !isLoading && error == nil { EmptyStateView(symbol: "photo", title: "No photos in this album") }
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle(album.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(selectionMode ? "Done" : "Select") {
                    selectionMode.toggle(); if !selectionMode { selectedIDs.removeAll() }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { Task { await saveWholeAlbum() } } label: { Label("Save album offline", systemImage: "arrow.down.to.line") }
                    Button { selectedIDs = Set(photos.map(\.id)); selectionMode = true } label: { Label("Select all", systemImage: "checkmark.circle") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selectionMode && !selectedIDs.isEmpty {
                HStack {
                    Text("\(selectedIDs.count) selected").font(.subheadline.weight(.semibold))
                    Spacer()
                    Button { Task { await saveSelectedToPhotos() } } label: { Label("Save", systemImage: "square.and.arrow.down") }
                    ShareLink(items: photos.filter { selectedIDs.contains($0.id) }.compactMap { $0.safeFullURL }) {
                        Image(systemName: "square.and.arrow.up").padding(.horizontal, 8)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 12).background(.bar)
            }
        }
        .sheet(item: $selectedPhoto) { photo in
            PhotoViewerView(title: album.title, url: photo.safeFullURL, localURL: nil)
        }
        .task { await loadPhotos(reset: true) }
    }

    private func loadPhotos(reset: Bool = false) async {
        guard !isLoading, reset || hasMore else { return }
        if reset { photos = []; page = 0; hasMore = true }
        isLoading = true; error = nil
        do {
            let batch = try await state.catalog.fetchAlbumPhotos(album, offset: page * 30)
            var seen = Set(photos.map(\.id))
            let new = batch.filter { seen.insert($0.id).inserted }
            photos.append(contentsOf: new); page += 1; hasMore = !batch.isEmpty && !new.isEmpty
        } catch { self.error = error.localizedDescription }
        isLoading = false
    }

    private func saveWholeAlbum() async {
        isSaving = true
        do { try await photoAlbums.save(album, modelName: modelName, using: state.catalog, appState: state); state.showToast("Album saved offline") }
        catch { state.showToast(error.localizedDescription) }
        isSaving = false
    }

    private func saveSelectedToPhotos() async {
        let selected = photos.filter { selectedIDs.contains($0.id) }
        guard !selected.isEmpty else { return }
        do {
            for photo in selected {
                guard let url = photo.safeFullURL else { continue }
                let (data, _) = try await URLSession.shared.data(from: url)
                try await PhotoLibraryManager.saveImage(data: data)
            }
            state.showToast("Saved selected photos")
            selectionMode = false; selectedIDs.removeAll()
        } catch { state.showToast(error.localizedDescription) }
    }
}

struct PhotoViewerView: View {
    let title: String
    let url: URL?
    let localURL: URL?
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var saved = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                Group {
                    if let localURL, let image = UIImage(contentsOfFile: localURL.path) {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else if let url {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image { image.resizable().scaledToFit() }
                            else { ProgressView().tint(.white) }
                        }
                    } else { ContentUnavailableView("Image unavailable", systemImage: "photo") }
                }
                .scaleEffect(scale)
                .gesture(MagnificationGesture().onChanged { scale = min(4, max(1, $0)) }.onEnded { _ in if scale < 1.1 { scale = 1 } })
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() }.foregroundStyle(.white) }
                ToolbarItem(placement: .principal) { Text(title).foregroundStyle(.white).lineLimit(1) }
                ToolbarItem(placement: .topBarTrailing) {
                    if let url {
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up").foregroundStyle(.white) }
                    }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
    }
}

struct SavedAlbumDetailView: View {
    let album: SavedAlbum
    @EnvironmentObject private var state: AppState
    @State private var selectedPhoto: SavedPhoto?
    private let columns = [GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(album.photos) { photo in
                    let url = LocalPersistence.documentsDirectory.appendingPathComponent(album.directoryName).appendingPathComponent(photo.fileName)
                    Button { selectedPhoto = photo } label: {
                        if let image = UIImage(contentsOfFile: url.path) {
                            Image(uiImage: image).resizable().scaledToFill().frame(height: 128).clipped()
                        } else { Color(uiColor: .tertiarySystemBackground).frame(height: 128) }
                    }.buttonStyle(.plain)
                }
            }
        }
        .navigationTitle(album.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { state.removeSavedAlbum(album.id) } label: { Image(systemName: "trash") }
            }
        }
        .sheet(item: $selectedPhoto) { photo in
            let url = LocalPersistence.documentsDirectory.appendingPathComponent(album.directoryName).appendingPathComponent(photo.fileName)
            PhotoViewerView(title: album.title, url: nil, localURL: url)
        }
    }
}
