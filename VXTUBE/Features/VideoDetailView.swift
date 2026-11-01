import SwiftUI

struct VideoDetailView: View {
    let video: Video
    var queue: [Video] = []
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var playback: PlaybackManager
    @EnvironmentObject private var downloads: DownloadManager
    @State private var related: [Video] = []
    @State private var models: [ModelRef] = []
    @State private var isLoadingRelated = true
    @State private var isLoadingModels = true
    @State private var error: String?
    @State private var isPreparing = false
    @State private var expandedDescription = false

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                hero
                actions
                metadata
                if !video.description.isEmpty { descriptionSection }
                modelsSection
                relatedSection
            }
            .padding(.bottom, 32)
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle(video.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await refresh() }
        .task { await loadDetails() }
        .navigationDestination(for: Video.self) { item in VideoDetailView(video: item, queue: related) }
        .navigationDestination(for: ModelRef.self) { ModelView(model: $0) }
    }

    private var hero: some View {
        ZStack {
            VideoArtwork(url: video.thumbnailURL, aspectRatio: 16 / 9, radius: 0)
            LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.42)], startPoint: .top, endPoint: .bottom)
            Button { startPlayback() } label: {
                Image(systemName: "play.fill").font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white).frame(width: 76, height: 76)
                    .background(.ultraThinMaterial.opacity(0.5), in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.55), lineWidth: 1))
            }
            .accessibilityLabel("Play video")
            VStack { Spacer(); HStack {
                if !video.duration.isEmpty { Text(video.duration).font(.caption.bold()).padding(.horizontal, 9).padding(.vertical, 5).background(.black.opacity(0.7), in: Capsule()) }
                Spacer()
            }.foregroundStyle(.white).padding(14) }
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity).aspectRatio(16 / 9)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button { startPlayback() } label: {
                Label(isPreparing ? "Loading" : "Play", systemImage: "play.fill")
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent).disabled(isPreparing)
            Button { state.toggleFavorite(video) } label: {
                Image(systemName: state.isFavorite(video.id) ? "heart.fill" : "heart")
                    .foregroundStyle(state.isFavorite(video.id) ? .red : .primary)
                    .frame(width: 46, height: 44)
            }.buttonStyle(.bordered)
            Button { downloads.enqueue(video); state.showToast("Added to downloads") } label: {
                Image(systemName: "arrow.down.to.line").frame(width: 46, height: 44)
            }.buttonStyle(.bordered)
            ShareLink(item: video.safePageURL ?? video.safeStreamURL ?? URL(fileURLWithPath: "/")) {
                Image(systemName: "square.and.arrow.up").frame(width: 46, height: 44)
            }.buttonStyle(.bordered)
        }.padding(.horizontal, 16)
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(video.title).font(.title2.bold())
            HStack(spacing: 14) {
                if !video.views.isEmpty { Label(video.views, systemImage: "eye") }
                if !video.likes.isEmpty { Label(video.likes, systemImage: "heart") }
                if !video.date.isEmpty { Label(video.date, systemImage: "calendar") }
            }.font(.caption).foregroundStyle(.secondary)
            if !video.category.isEmpty {
                Text(video.category.uppercased()).font(.caption2.weight(.bold)).tracking(1)
                    .foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(AppPalette.card, in: Capsule())
            }
        }.padding(.horizontal, 18)
    }

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "About this video")
            Text(video.description)
                .font(.subheadline).foregroundStyle(.secondary).lineSpacing(3)
                .lineLimit(expandedDescription ? nil : 4).padding(.horizontal, 18)
            Button(expandedDescription ? "Show less" : "Read more") { expandedDescription.toggle() }
                .font(.subheadline.weight(.semibold)).padding(.horizontal, 18)
        }
    }

    private var modelsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "People")
            if isLoadingModels && models.isEmpty { ProgressView().padding(.horizontal, 18) }
            else if models.isEmpty { Text("No people information available.").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 18) }
            else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(models) { model in
                            NavigationLink(value: model) {
                                VStack(spacing: 7) {
                                    ModelAvatar(model: model, size: 62)
                                    Text(model.name).font(.caption.weight(.medium)).lineLimit(1).foregroundStyle(.primary)
                                    Button { state.toggleFavoriteModel(model) } label: {
                                        Image(systemName: state.isFavoriteModel(model.url) ? "heart.fill" : "heart")
                                            .foregroundStyle(state.isFavoriteModel(model.url) ? .red : .secondary)
                                    }.buttonStyle(.plain)
                                }.frame(width: 76)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 18)
                }
            }
        }
    }

    private var relatedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "Related videos", trailing: "Refresh") { Task { await refreshRelated() } }
            if isLoadingRelated && related.isEmpty { ProgressView().frame(maxWidth: .infinity).padding() }
            else if let error, related.isEmpty { ErrorBanner(message: error) { Task { await refreshRelated() } } }
            else if related.isEmpty { Text("No recommendations yet.").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 18) }
            else {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(related) { item in
                        NavigationLink(value: item) {
                            VideoCard(video: item, onFavorite: { state.toggleFavorite(item) }, isFavorite: state.isFavorite(item.id))
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 16)
            }
        }
    }

    private func startPlayback() {
        guard !isPreparing else { return }
        isPreparing = true
        let resume = state.resumePosition(for: video.id)
        Task {
            await playback.play(video, queue: queue.isEmpty ? [video] : queue, startAt: resume)
            isPreparing = false
            if let error = playback.lastError { state.showToast(error) }
        }
    }

    private func loadDetails() async {
        async let relatedTask: Void = refreshRelated()
        async let modelsTask: Void = refreshModels()
        _ = await (relatedTask, modelsTask)
    }

    private func refresh() async { await loadDetails() }
    private func refreshRelated() async {
        isLoadingRelated = true
        do { related = try await state.catalog.fetchRelated(video, limit: 12); error = nil }
        catch { self.error = error.localizedDescription }
        isLoadingRelated = false
    }
    private func refreshModels() async {
        isLoadingModels = true
        do { models = try await state.catalog.fetchVideoModels(video) }
        catch { if models.isEmpty { state.showToast(error.localizedDescription) } }
        isLoadingModels = false
    }
}
