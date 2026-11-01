import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var playback: PlaybackManager
    @EnvironmentObject private var downloads: DownloadManager
    @State private var showSearch = false
    @State private var showAllHistory = false
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                header
                if let error = state.homeError, state.videos.isEmpty {
                    ErrorBanner(message: error) { Task { await state.loadHome(reset: true) } }
                }
                if let featured = state.featuredVideo {
                    featuredSection(featured)
                } else if state.isLoading {
                    featuredSkeleton
                } else if state.homeError == nil {
                    EmptyStateView(symbol: "rectangle.stack", title: "No videos yet", message: "Connect a catalog in Settings to populate your home feed.")
                }
                if !state.history.isEmpty { continueWatching }
                categoryPicker
                if !state.videos.isEmpty {
                    SectionHeading(title: state.selectedCategory == "All" ? "Discover" : state.selectedCategory)
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(Array(state.videos.dropFirst()), id: \.id) { video in
                            NavigationLink(value: video) {
                                VideoCard(video: video, onFavorite: { state.toggleFavorite(video) },
                                          isFavorite: state.isFavorite(video.id), progress: state.history.first(where: { $0.video.id == video.id }).map { $0.position / max(1, $0.duration) })
                            }
                            .buttonStyle(.plain)
                            .onAppear {
                                if state.videos.suffix(5).contains(where: { $0.id == video.id }) {
                                    Task { await state.loadHome() }
                                }
                            }
                        }
                    }.padding(.horizontal, 16)
                }
                if state.isLoading && !state.videos.isEmpty { ProgressView().frame(maxWidth: .infinity).padding() }
                if !state.hasMore && !state.videos.isEmpty {
                    Text("You’re all caught up").font(.caption).foregroundStyle(.tertiary).frame(maxWidth: .infinity).padding(.vertical, 20)
                }
            }
            .padding(.top, 8).padding(.bottom, 28)
        }
        .background(Color(uiColor: .systemBackground))
        .refreshable { await state.refreshHome() }
        .navigationTitle("VXTUBE")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSearch = true } label: { Image(systemName: "magnifyingglass") }
                    .accessibilityLabel("Search videos")
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { SettingsView() } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
            }
        }
        .navigationDestination(for: Video.self) { video in VideoDetailView(video: video, queue: state.videos) }
        .navigationDestination(for: ModelRef.self) { model in ModelView(model: model) }
        .navigationDestination(for: AlbumRef.self) { album in AlbumView(album: album, modelName: album.modelName) }
        .sheet(isPresented: $showSearch) { NavigationStack { SearchView() } }
        .onAppear {
            if state.videos.isEmpty && !state.isLoading { Task { await state.loadHome(reset: true) } }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Good to see you").font(.subheadline).foregroundStyle(.secondary)
                Text("Explore something new").font(.title2.bold())
            }
            Spacer()
            Button { state.selectedTab = .reels } label: {
                Image(systemName: "play.rectangle.on.rectangle.fill")
                    .font(.title2).foregroundStyle(.primary)
                    .frame(width: 46, height: 46).background(AppPalette.card, in: Circle())
            }
            .accessibilityLabel("Open Reels")
        }.padding(.horizontal, 18)
    }

    private func featuredSection(_ video: Video) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "Featured")
            NavigationLink(value: video) {
                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .bottomLeading) {
                        VideoArtwork(url: video.thumbnailURL, aspectRatio: 16 / 9, radius: 18)
                        LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .center, endPoint: .bottom)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        VStack(alignment: .leading, spacing: 7) {
                            Label("FEATURED", systemImage: "sparkles").font(.caption2.bold()).tracking(1.1)
                            Text(video.title).font(.title3.bold()).lineLimit(2)
                            Label("Watch now", systemImage: "play.fill").font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(.white).padding(16)
                    }
                }
            }.buttonStyle(.plain).padding(.horizontal, 16)
        }
    }

    private var featuredSkeleton: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "Featured")
            RoundedRectangle(cornerRadius: 18).fill(AppPalette.card).aspectRatio(16 / 9, contentMode: .fit)
                .overlay { ProgressView() }.padding(.horizontal, 16)
        }
    }

    private var continueWatching: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "Continue watching", trailing: "See all") { showAllHistory = true }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(state.history.prefix(8)) { entry in
                        Button {
                            Task { await playback.play(entry.video, queue: state.history.map(\.video), startAt: entry.position) }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack(alignment: .bottomLeading) {
                                    VideoArtwork(url: entry.video.thumbnailURL, aspectRatio: 16 / 9, radius: 12).frame(width: 190)
                                    GeometryReader { proxy in
                                        ZStack(alignment: .leading) {
                                            Rectangle().fill(.white.opacity(0.3))
                                            Rectangle().fill(Color.accentColor).frame(width: proxy.size.width * min(1, entry.position / max(1, entry.duration)))
                                        }
                                    }.frame(height: 3).padding(.horizontal, 0)
                                }
                                Text(entry.video.title).font(.caption.weight(.semibold)).foregroundStyle(.primary).lineLimit(2).frame(width: 190, alignment: .leading)
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 16)
            }
        }
        .sheet(isPresented: $showAllHistory) { NavigationStack { LibraryView(initialSegment: .history) } }
    }

    private var categoryPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(state.categories, id: \.self) { category in
                    Button {
                        Task { await state.selectCategory(category) }
                    } label: {
                        Text(category).font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 15).padding(.vertical, 9)
                            .background(state.selectedCategory == category ? Color.accentColor : AppPalette.card, in: Capsule())
                            .foregroundStyle(state.selectedCategory == category ? Color.white : Color.primary)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 16)
        }
    }
}
