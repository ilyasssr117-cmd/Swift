import SwiftUI
import AVKit
import UIKit

struct AppPalette {
    static let accent = Color.accentColor
    static let card = Color(uiColor: .secondarySystemBackground)
    static let muted = Color.secondary
    static let separator = Color(uiColor: .separator).opacity(0.35)
}

struct VideoArtwork: View {
    let url: String?
    var aspectRatio: CGFloat = 16 / 9
    var radius: CGFloat = 14

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color(uiColor: .tertiarySystemBackground))
                if let imageURL = Video.safeURL(url) {
                    AsyncImage(url: imageURL, transaction: Transaction(animation: .easeInOut(duration: 0.2))) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFill()
                        case .failure: placeholder
                        case .empty: placeholder.overlay { ProgressView().tint(.secondary) }
                        @unknown default: placeholder
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                } else { placeholder }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [Color(uiColor: .tertiarySystemFill), Color(uiColor: .secondarySystemBackground)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "play.rectangle.fill").font(.system(size: 28, weight: .light)).foregroundStyle(.tertiary)
        }
    }
}

struct VideoCard: View {
    let video: Video
    var onTap: (() -> Void)? = nil
    var onFavorite: (() -> Void)? = nil
    var isFavorite = false
    var progress: Double? = nil
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var appSettings: AppSettings
    @EnvironmentObject private var previewManager: PreviewManager
    @EnvironmentObject private var playback: PlaybackManager

    @ViewBuilder var body: some View {
        if let onTap {
            Button(action: onTap) { cardContent }.buttonStyle(.plain)
        } else {
            cardContent
        }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                VideoArtwork(url: video.thumbnailURL)
                VideoPreviewOverlay(videoID: video.id)
                if !video.duration.isEmpty {
                    Text(video.duration)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(.black.opacity(0.72), in: Capsule())
                        .foregroundStyle(.white)
                        .padding(7)
                }
                if let progress, progress > 0 {
                    VStack { Spacer(); GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.white.opacity(0.35))
                            Rectangle().fill(Color.accentColor).frame(width: proxy.size.width * min(1, max(0, progress)))
                        }
                    }.frame(height: 3) }
                }
            }
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(video.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                    HStack(spacing: 8) {
                        if !video.views.isEmpty { Label(video.views, systemImage: "eye") }
                        if !video.date.isEmpty { Text(video.date) }
                    }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let onFavorite {
                    Button(action: onFavorite) {
                        Image(systemName: isFavorite ? "heart.fill" : "heart")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(isFavorite ? .red : .secondary)
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(isFavorite ? "Remove favorite" : "Add favorite")
                }
            }
        }
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.38, pressing: { pressing in
            if pressing {
                Task {
                    await previewManager.start(
                        video: video,
                        catalog: appState.catalog,
                        sound: appSettings.previewSound,
                        playbackIsActive: playback.player != nil || playback.isMiniPlayer
                    )
                }
            } else {
                previewManager.stop()
            }
        }, perform: {})
    }
}

struct VideoPreviewOverlay: View {
    let videoID: String
    @EnvironmentObject private var previewManager: PreviewManager

    var body: some View {
        Group {
            if previewManager.videoID == videoID {
                ZStack {
                    if let player = previewManager.player {
                        AVPlayerSurface(player: player, allowsPiP: false)
                    } else if previewManager.isLoading {
                        Color.black.opacity(0.4).overlay { ProgressView().tint(.white) }
                    }
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.accentColor, lineWidth: 2)
                }
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.2), value: previewManager.videoID)
        .onDisappear {
            if previewManager.videoID == videoID { previewManager.stop() }
        }
    }
}

struct ModelAvatar: View {
    let model: ModelRef
    var size: CGFloat = 48
    var body: some View {
        Group {
            if let url = model.safeImageURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                    else { avatarPlaceholder }
                }
            } else { avatarPlaceholder }
        }
        .frame(width: size, height: size).clipShape(Circle())
        .overlay(Circle().stroke(AppPalette.separator, lineWidth: 1))
    }
    private var avatarPlaceholder: some View {
        Circle().fill(Color(uiColor: .tertiarySystemFill))
            .overlay { Image(systemName: "person.fill").foregroundStyle(.secondary) }
    }
}

struct SectionHeading: View {
    let title: String
    var trailing: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        HStack {
            Text(title).font(.title3.bold())
            Spacer()
            if let trailing, let action {
                Button(trailing, action: action).font(.subheadline.weight(.semibold))
            }
        }.padding(.horizontal, 18)
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    var message: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            if let message { Text(message) }
        } actions: {
            if let actionTitle, let action { Button(actionTitle, action: action).buttonStyle(.borderedProminent) }
        }
        .frame(maxWidth: .infinity, minHeight: 220)
    }
}

struct ErrorBanner: View {
    let message: String
    var retry: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "wifi.exclamationmark").font(.title2).foregroundStyle(.secondary)
            Text(message).font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
            if let retry { Button("Try Again", action: retry).buttonStyle(.bordered) }
        }.padding(24).frame(maxWidth: .infinity)
    }
}

struct AVPlayerSurface: UIViewControllerRepresentable {
    let player: AVPlayer?
    var allowsPiP = true

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = false
        controller.videoGravity = .resizeAspect
        controller.allowsPictureInPicturePlayback = allowsPiP
        controller.updatesNowPlayingInfoCenter = true
        return controller
    }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
        controller.allowsPictureInPicturePlayback = allowsPiP
    }
}

struct CircularIconButton: View {
    let symbol: String
    var tint: Color = .primary
    var size: CGFloat = 42
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint).frame(width: size, height: size)
                .background(Color(uiColor: .secondarySystemBackground).opacity(0.88), in: Circle())
        }.buttonStyle(.plain)
    }
}

struct MiniPlayerBar: View {
    @EnvironmentObject private var playback: PlaybackManager
    var body: some View {
        if let video = playback.currentVideo {
            HStack(spacing: 10) {
                Button { playback.openFullScreen() } label: {
                    HStack(spacing: 10) {
                        VideoArtwork(url: video.thumbnailURL, aspectRatio: 1, radius: 8).frame(width: 46, height: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(video.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(playback.isPlaying ? "Playing" : "Paused").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.buttonStyle(.plain)
                Spacer(minLength: 4)
                Button { playback.togglePlayback() } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 36, height: 40)
                }.buttonStyle(.plain)
                Button { playback.close() } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold)).frame(width: 32, height: 40)
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(AppPalette.separator))
            .padding(.horizontal, 10).padding(.bottom, 4)
        }
    }
}

struct ToastOverlay: View {
    let message: String
    var body: some View {
        Text(message).font(.subheadline.weight(.medium)).foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(.black.opacity(0.82), in: Capsule())
            .shadow(radius: 8).padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}


struct AVPlayerLayerSurface: UIViewRepresentable {
    let player: AVPlayer?
    let onLayerCreated: (AVPlayerLayer) -> Void

    func makeUIView(context: Context) -> PlayerLayerHostView {
        let view = PlayerLayerHostView()
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        onLayerCreated(view.playerLayer)
        return view
    }

    func updateUIView(_ view: PlayerLayerHostView, context: Context) {
        view.playerLayer.player = player
        onLayerCreated(view.playerLayer)
    }

    static func dismantleUIView(_ view: PlayerLayerHostView, coordinator: ()) {
        view.playerLayer.player = nil
    }
}

final class PlayerLayerHostView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
