import SwiftUI
import AVKit

struct ReelsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var previews: PreviewManager
    @Environment(\.scenePhase) private var scenePhase
    @State private var activeID: String?
    @State private var player: AVPlayer?
    @State private var isMuted = false
    @State private var isFast = false
    @State private var showControls = true
    @State private var skipFeedback: String?
    @State private var heartAnimationID: String?
    @AppStorage("reels_clear_mode_v1") private var clearMode = false

    var body: some View {
        Group {
            if state.reels.isEmpty && state.isLoadingReels {
                ProgressView("Loading Reels…").frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
            } else if state.reels.isEmpty {
                VStack(spacing: 18) {
                    if let error = state.reelError {
                        ErrorBanner(message: error) { Task { await state.loadReels(reset: true) } }
                            .foregroundStyle(.white)
                    } else {
                        ContentUnavailableView("No Reels", systemImage: "play.rectangle.on.rectangle", description: Text("Connect a catalog that provides a Reels feed."))
                            .foregroundStyle(.white)
                    }
                    Button("Try Again") { Task { await state.loadReels(reset: true) } }.buttonStyle(.borderedProminent)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
            } else {
                GeometryReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(state.reels.indices), id: \.self) { index in
                                let reel = state.reels[index]
                                ReelPageView(
                                    reel: reel,
                                    player: activeID == reel.id ? player : nil,
                                    isMuted: $isMuted,
                                    showControls: $showControls,
                                    isFast: $isFast,
                                    skipFeedback: $skipFeedback,
                                    heartAnimationID: $heartAnimationID,
                                    onLike: { state.toggleReelFavorite(reel.id) },
                                    onDoubleTapLike: { state.likeReel(reel.id) },
                                    isLiked: state.isReelFavorite(reel.id),
                                    clearMode: clearMode,
                                    onMute: toggleMute,
                                    onDownload: { downloads.enqueue(reel.asVideo); state.showToast("Added to downloads") },
                                    onSaveToPhotos: { Task { do { try await downloads.downloadAndSaveToPhotos(reel.asVideo); state.showToast("Saved to Photos") } catch { state.showToast(error.localizedDescription) } } },
                                    onFavorite: { state.toggleFavorite(reel.asVideo); state.showToast(state.isFavorite(reel.id) ? "Saved to favorites" : "Removed from favorites") },
                                    onNext: { if index >= state.reels.count - 3 { Task { await state.loadReels() } } }
                                )
                                .frame(width: proxy.size.width, height: proxy.size.height)
                                .id(reel.id)
                                .containerRelativeFrame(.vertical)
                                .onAppear {
                                    if activeID == nil { activate(reel) }
                                    if index >= state.reels.count - 3 { Task { await state.loadReels() } }
                                }
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $activeID)
                    .background(.black)
                    .onChange(of: activeID) { _, newID in
                        guard let newID, let reel = state.reels.first(where: { $0.id == newID }) else { return }
                        activate(reel)
                        state.trimReels(around: newID)
                    }
                }
                .ignoresSafeArea(edges: .top)
                .background(.black)
                .overlay(alignment: .topLeading) {
                    HStack {
                        Spacer().frame(width: 44)
                        Spacer()
                        VStack(spacing: 4) {
                            Text("For You").font(.headline.bold()).foregroundStyle(.white)
                            Capsule().fill(.white).frame(width: 18, height: 3)
                        }
                        Spacer()
                        Button { clearMode.toggle() } label: {
                            Image(systemName: clearMode ? "eye.slash" : "eye")
                                .font(.headline).foregroundStyle(.white).frame(width: 44, height: 44)
                        }.accessibilityLabel(clearMode ? "Show controls" : "Hide controls")
                    }.padding(.horizontal, 12).padding(.top, 52)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { if state.reels.isEmpty { await state.loadReels(reset: true) } }
        .onChange(of: state.selectedTab) { _, tab in
            guard tab == .reels else { player?.pause(); isFast = false; return }
            if let reel = state.reels.first(where: { $0.id == activeID }) ?? state.reels.first { activate(reel) }
        }
        .onChange(of: scenePhase) { _, phase in
            guard state.selectedTab == .reels else { return }
            if phase == .active { player?.play() } else { player?.pause(); isFast = false }
        }
        .onDisappear { player?.pause(); player = nil; isFast = false }
    }

    private func activate(_ reel: ReelItem) {
        guard state.selectedTab == .reels, let url = reel.safeVideoURL else { return }
        if activeID != reel.id { activeID = reel.id }
        if let current = player?.currentItem?.asset as? AVURLAsset, current.url == url { player?.play(); return }
        previews.stop()
        player?.pause()
        let item = AVPlayerItem(url: url)
        let next = AVPlayer(playerItem: item)
        next.isMuted = isMuted
        next.automaticallyWaitsToMinimizeStalling = true
        player = next
        next.play()
        if let index = state.reels.firstIndex(where: { $0.id == reel.id }) {
            for candidate in state.reels.dropFirst(index + 1).prefix(2) {
                guard let candidateURL = candidate.safeVideoURL else { continue }
                Task.detached(priority: .utility) {
                    _ = try? await AVURLAsset(url: candidateURL).load(.isPlayable)
                }
            }
        }
    }

    private func toggleMute() {
        isMuted.toggle(); player?.isMuted = isMuted
    }
}

private struct ReelPageView: View {
    let reel: ReelItem
    let player: AVPlayer?
    @Binding var isMuted: Bool
    @Binding var showControls: Bool
    @Binding var isFast: Bool
    @Binding var skipFeedback: String?
    @Binding var heartAnimationID: String?
    let onLike: () -> Void
    let onDoubleTapLike: () -> Void
    let isLiked: Bool
    let clearMode: Bool
    let onMute: () -> Void
    let onDownload: () -> Void
    let onSaveToPhotos: () -> Void
    let onFavorite: () -> Void
    let onNext: () -> Void
    @State private var progress: Double = 0
    @State private var duration: Double = 0
    @State private var feedbackTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.ignoresSafeArea()
                if let player {
                    AVPlayerSurface(player: player, allowsPiP: false).ignoresSafeArea()
                } else if let url = reel.safeThumbURL {
                    AsyncImage(url: url) { image in image.resizable().scaledToFit() }
                        placeholder: { ProgressView().tint(.white) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Image(systemName: "play.rectangle.fill").font(.system(size: 54)).foregroundStyle(.white.opacity(0.3))
                }
                LinearGradient(colors: [.clear, .black.opacity(0.05), .black.opacity(0.76)], startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)
                    .opacity(clearMode ? 0 : 1)
                if let skipFeedback {
                    Label("10 seconds", systemImage: skipFeedback)
                        .font(.headline.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10).background(.black.opacity(0.58), in: Capsule())
                        .transition(.scale.combined(with: .opacity))
                }
                if heartAnimationID == reel.id {
                    Image(systemName: "heart.fill").font(.system(size: 92)).foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.25), radius: 12)
                        .transition(.scale.combined(with: .opacity))
                }
                VStack(spacing: 0) {
                    Spacer()
                    HStack(alignment: .bottom, spacing: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            if !reel.author.isEmpty {
                                HStack(spacing: 8) {
                                    avatar
                                    Text(reel.author).font(.subheadline.bold()).foregroundStyle(.white)
                                }
                            }
                            if !reel.title.isEmpty { Text(reel.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(3) }
                            if !reel.tags.isEmpty {
                                Text(reel.tags.prefix(4).map { "#\($0)" }.joined(separator: "  "))
                                    .font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                            }
                            HStack(spacing: 12) {
                                Label(reel.views.formatted(.number.notation(.compactName)), systemImage: "eye")
                                Text("\(reel.durationSeconds)s")
                            }.font(.caption).foregroundStyle(.white.opacity(0.75))
                        }
                        Spacer(minLength: 0)
                        VStack(spacing: 22) {
                            railButton(symbol: isLiked ? "heart.fill" : "heart", value: reel.likes.formatted(.number.notation(.compactName)), tint: isLiked ? .red : .white, action: onLike)
                            Menu {
                                Button(action: onFavorite) { Label("Toggle favorite", systemImage: "heart") }
                                Button(action: onDownload) { Label("Download video", systemImage: "arrow.down.to.line") }
                                Button(action: onSaveToPhotos) { Label("Save to Photos", systemImage: "photo") }
                            } label: {
                                VStack(spacing: 5) { Image(systemName: "ellipsis").font(.title2); Text("More").font(.caption2) }
                                    .foregroundStyle(.white).frame(maxWidth: .infinity)
                            }
                                            .frame(width: 56)
                            .accessibilityLabel("More video actions")
                            railButton(symbol: isMuted ? "speaker.slash" : "speaker.wave.2", value: "Sound", action: onMute)
                            if let shareURL = reel.safeVideoURL {
                                ShareLink(item: shareURL) {
                                    VStack(spacing: 5) { Image(systemName: "square.and.arrow.up").font(.title2); Text("Share").font(.caption2) }
                                        .foregroundStyle(.white)
                                }
                            } else {
                                Button {} label: {
                                    VStack(spacing: 5) { Image(systemName: "square.and.arrow.up").font(.title2); Text("Share").font(.caption2) }
                                        .foregroundStyle(.white.opacity(0.4))
                                }.disabled(true)
                            }
                        }.frame(width: 56)
                    }
                    .padding(.horizontal, 16).padding(.bottom, 16)
                    .opacity(clearMode ? 0 : (showControls ? 1 : 0.92))
                    .allowsHitTesting(!clearMode)
                    if let player, !clearMode {
                        Slider(value: Binding(get: { progress }, set: { newValue in
                            progress = newValue
                            player.seek(to: CMTime(seconds: duration * newValue, preferredTimescale: 600))
                        }), in: 0...1)
                        .tint(.white).padding(.horizontal, 14)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2, coordinateSpace: .local) { location in
                let fraction = proxy.size.width > 0 ? location.x / proxy.size.width : 0.5
                if fraction <= 0.18 {
                    seek(by: -10, player: player)
                    skipFeedback = "gobackward.10"
                } else if fraction >= 0.82 {
                    seek(by: 10, player: player)
                    skipFeedback = "goforward.10"
                } else {
                    onDoubleTapLike()
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.55)) { heartAnimationID = reel.id }
                    Task { try? await Task.sleep(for: .milliseconds(520)); withAnimation { if heartAnimationID == reel.id { heartAnimationID = nil } } }
                }
                feedbackTask?.cancel()
                feedbackTask = Task { try? await Task.sleep(for: .milliseconds(800)); withAnimation { skipFeedback = nil } }
            }
            .onTapGesture(count: 1) {
                guard let player else { return }
                if player.timeControlStatus == .playing { player.pause() } else { player.play() }
                showControls.toggle()
            }
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.14).onChanged { _ in
                    guard let player else { return }
                    guard player.timeControlStatus == .playing else { return }
                    isFast = true; player.rate = 2
                }.onEnded { _ in
                    isFast = false; player?.rate = 1
                }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 24).onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height), let player else { return }
                    let seconds = value.translation.width > 0 ? -10.0 : 10.0
                    let newTime = max(0, player.currentTime().seconds + seconds)
                    player.seek(to: CMTime(seconds: newTime, preferredTimescale: 600))
                    withAnimation { skipFeedback = seconds > 0 ? "goforward.10" : "gobackward.10" }
                    feedbackTask?.cancel()
                    feedbackTask = Task { try? await Task.sleep(for: .milliseconds(650)); withAnimation { skipFeedback = nil } }
                }
            )
            .onChange(of: player?.currentItem?.duration.seconds ?? 0) { _, value in duration = value.isFinite ? value : 0 }
            .task(id: player == nil ? "none" : reel.id) {
                guard let player else { progress = 0; return }
                while !Task.isCancelled {
                    let time = player.currentTime().seconds
                    if duration > 0 && time.isFinite { progress = min(1, max(0, time / duration)) }
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
        }
    }

    private func seek(by seconds: Double, player: AVPlayer?) {
        guard let player else { return }
        let current = player.currentTime().seconds
        let total = player.currentItem?.duration.seconds ?? .greatestFiniteMagnitude
        let upper = total.isFinite && total > 0 ? total : max(0, current + seconds)
        let target = min(upper, max(0, current + seconds))
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private var avatar: some View {
        Group {
            if let url = Video.safeURL(reel.avatarURL) {
                AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { Circle().fill(.white.opacity(0.2)) }
            } else { Circle().fill(.white.opacity(0.2)).overlay(Image(systemName: "person.fill").foregroundStyle(.white)) }
        }.frame(width: 34, height: 34).clipShape(Circle())
    }

    private func railButton(symbol: String, value: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 24, weight: .semibold)).foregroundStyle(tint)
                Text(value).font(.caption2.weight(.medium)).foregroundStyle(.white).lineLimit(1)
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
