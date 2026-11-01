import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var playback: PlaybackManager
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var scope: SearchScope = .videos
    @State private var sort: SearchSort = .relevance
    @State private var videos: [Video] = []
    @State private var people = PeopleSearchResult()
    @State private var albums: [AlbumRef] = []
    @State private var isSearching = false
    @State private var error: String?
    @State private var didSearch = false

    var body: some View {
        Group {
            if !didSearch && query.isEmpty {
                recentSearches
            } else if isSearching {
                ProgressView("Searching…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                ErrorBanner(message: error) { Task { await search() } }
            } else {
                results
            }
        }
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search videos, people, albums")
        .searchScopes($scope) { ForEach(SearchScope.allCases) { item in Text(item.title).tag(item) } }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort by", selection: $sort) {
                        ForEach(SearchSort.allCases) { item in Text(item.title).tag(item) }
                    }
                } label: { Image(systemName: "arrow.up.arrow.down") }
            }
        }
        .onSubmit(of: .search) { Task { await search() } }
        .onChange(of: sort) { _, _ in if didSearch { Task { await search() } } }
        .navigationDestination(for: Video.self) { video in VideoDetailView(video: video, queue: videos) }
        .navigationDestination(for: ModelRef.self) { ModelView(model: $0) }
        .navigationDestination(for: AlbumRef.self) { AlbumView(album: $0, modelName: $0.modelName) }
    }

    private var recentSearches: some View {
        List {
            if !state.searchHistory.isEmpty {
                Section {
                    ForEach(state.searchHistory, id: \.self) { term in
                        Button {
                            query = term
                            Task { await search() }
                        } label: {
                            Label(term, systemImage: "clock.arrow.circlepath").foregroundStyle(.primary)
                        }
                    }.onDelete { offsets in
                        var updated = state.searchHistory
                        updated.remove(atOffsets: offsets)
                        state.clearSearchHistory()
                        updated.reversed().forEach { state.addSearchTerm($0) }
                    }
                } header: {
                    HStack {
                        Text("Recent searches")
                        Spacer()
                        Button("Clear") { state.clearSearchHistory() }.font(.caption)
                    }
                }
            }
            Section { ContentUnavailableView("Start searching", systemImage: "magnifyingglass", description: Text("Search your connected catalog.")) }
        }.listStyle(.insetGrouped)
    }

    @ViewBuilder private var results: some View {
        if scope == .videos {
            ScrollView {
                LazyVStack(spacing: 14) {
                    if videos.isEmpty { EmptyStateView(symbol: "magnifyingglass", title: "No results", message: "Try a different search term.") }
                    ForEach(videos) { video in
                        NavigationLink(value: video) {
                            HStack(spacing: 12) {
                                VideoArtwork(url: video.thumbnailURL).frame(width: 132)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(video.title).font(.subheadline.weight(.semibold)).lineLimit(3).foregroundStyle(.primary)
                                    Text([video.duration, video.views].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding(16)
            }
        } else if scope == .people {
            List {
                if people.models.isEmpty && people.albums.isEmpty { ContentUnavailableView("No people found", systemImage: "person.2") }
                if !people.models.isEmpty {
                    Section("People") {
                        ForEach(people.models) { model in
                            NavigationLink(value: model) {
                                HStack(spacing: 12) { ModelAvatar(model: model, size: 44); Text(model.name).font(.body.weight(.medium)) }
                            }
                        }
                    }
                }
                if !people.albums.isEmpty {
                    Section("Albums") {
                        ForEach(people.albums) { album in
                            NavigationLink(value: album) { albumRow(album) }
                        }
                    }
                }
            }.listStyle(.insetGrouped)
        } else {
            List {
                if albums.isEmpty { ContentUnavailableView("No albums found", systemImage: "photo.on.rectangle") }
                ForEach(albums) { album in NavigationLink(value: album) { albumRow(album) } }
            }.listStyle(.insetGrouped)
        }
    }

    private func albumRow(_ album: AlbumRef) -> some View {
        HStack(spacing: 12) {
            VideoArtwork(url: album.thumbnailURL, aspectRatio: 1, radius: 10).frame(width: 68)
            VStack(alignment: .leading, spacing: 3) {
                Text(album.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                if let model = album.modelName { Text(model).font(.caption).foregroundStyle(.secondary) }
            }
        }.padding(.vertical, 3)
    }

    @MainActor private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isSearching = true; error = nil; didSearch = true
        state.addSearchTerm(text)
        do {
            switch scope {
            case .videos: videos = try await state.catalog.searchVideos(query: text, page: 0, pageSize: 40, sort: sort)
            case .people: people = try await state.catalog.searchPeople(text)
            case .albums:
                let all = try await state.catalog.fetchAllAlbums(page: 0)
                albums = all.filter { "\($0.title) \($0.modelName ?? "")".localizedCaseInsensitiveContains(text) }
            }
        } catch { self.error = error.localizedDescription }
        isSearching = false
    }
}
