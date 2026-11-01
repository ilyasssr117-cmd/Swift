import SwiftUI
import AVKit

struct VideoPlayerScreen: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var playback: PlaybackManager
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var controlsVisible = true
    @State private var isScrubbing = false
    @State private var scrubValue = 0.0
    @State private var hideTask: Task<Void, Never>?
    @State private var speed: Float = 1
    @State private var showQueue = false

    private let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player = playback.player {
                AVPlayerLayerSurface(player: player) { layer in playback.attachPictureInPictureLayer(layer) }
                    .ignoresSafeArea()
            } else {
                ProgressView().tint(.white)
            }
            if controlsVisible {
                controls
                    .transition(.opacity)
            }
            if playback.isBuffering {
                ProgressView().tint(.white).scaleEffect(1.2)
            }
            if let error = playback.lastError {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                    Text(error).multilineTextAlignment(.center)
                    Button("Try Again") { if let video = playback.currentVideo { Task { await playback.play(video, queue: playback.queueVideos, startAt: playback.currentTime) } } }.buttonStyle(.borderedProminent)
                    Button("Close") { playback.close() }.buttonStyle(.bordered)
                }.foregroundStyle(.white).padding(30)
            }
        }
        .statusBarHidden(true)
        .contentShape(Rectangle())
        .onTapGesture { toggleControls() }
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.18).onChanged { _ in playback.setRate(2) }
                .onEnded { _ in playback.setRate(speed); revealControls() }
        )
        .onAppear { scrubValue = playback.currentTime; scheduleHide() }
        .onDisappear { hideTask?.cancel() }
        .sheet(isPresented: $showQueue) { queueSheet }
        .preferredColorScheme(.dark)
    }

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { playback.minimize() } label: {
                    Image(systemName: "chevron.down").font(.headline).foregroundStyle(.white)
                        .frame(width: 42, height: 42).background(.black.opacity(0.36), in: Circle())
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(playback.currentVideo?.title ?? "Now Playing").font(.subheadline.bold()).lineLimit(1)
                    Text("VXTUBE Player").font(.caption).foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                Menu {
                    Section("Playback speed") {
                    ForEach(speeds, id: \.self) { value in
                        Button { speed = value; playback.setRate(value) } label: {
                            if speed == value { Label(speedLabel(value), systemImage: "checkmark") }
                            else { Text(speedLabel(value)) }
                        }
                    }
                    }
                    if let video = playback.currentVideo, !video.qualities.isEmpty {
                        Section("Video quality") {
                            ForEach(video.qualities.sorted(by: { $0.height > $1.height })) { quality in
                                Button("\(quality.height)p") { playback.setQuality(quality.height) }
                            }
                        }
                    }
                } label: {
                    Text(speedLabel(speed)).font(.subheadline.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 9).background(.black.opacity(0.35), in: Capsule())
                }
                Button { playback.toggleMute() } label: {
                    Image(systemName: playback.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.headline).foregroundStyle(.white).frame(width: 42, height: 42)
                }
                if playback.pictureInPictureSupported {
                    Button { playback.startPictureInPicture() } label: {
                        Image(systemName: "pip.enter").font(.headline).foregroundStyle(.white).frame(width: 42, height: 42)
                    }.accessibilityLabel("Start Picture in Picture")
                }
            }
            .padding(.horizontal, 16).padding(.top, 16)
            Spacer()
            HStack(spacing: 38) {
                Button { playback.skip(-10); revealControls() } label: {
                    Image(systemName: "gobackward.10").font(.system(size: 38, weight: .regular)).foregroundStyle(.white)
                }
                Button { playback.togglePlayback(); revealControls() } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 38, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 82, height: 82).background(.black.opacity(0.38), in: Circle())
                }
                Button { playback.skip(10); revealControls() } label: {
                    Image(systemName: "goforward.10").font(.system(size: 38, weight: .regular)).foregroundStyle(.white)
                }
            }
            Spacer()
            VStack(spacing: 12) {
                HStack {
                    Text(timeString(isScrubbing ? scrubValue : playback.currentTime))
                    Slider(value: Binding(get: { isScrubbing ? scrubValue : playback.currentTime }, set: { newValue in
                        scrubValue = newValue; isScrubbing = true
                    }), in: 0...max(1, playback.duration), onEditingChanged: { editing in
                        isScrubbing = editing
                        if !editing { playback.seek(to: scrubValue); scheduleHide() }
                        else { hideTask?.cancel() }
                    }).tint(.white)
                    Text(timeString(playback.duration))
                }.font(.caption.monospacedDigit()).foregroundStyle(.white)
                HStack {
                    Button { showQueue = true } label: { Label("Queue", systemImage: "list.bullet") }
                    Spacer()
                    Button {
                        if let video = playback.currentVideo { downloads.enqueue(video); state.showToast("Added to downloads") }
                    } label: { Label("Download", systemImage: "arrow.down.to.line") }
                    Spacer()
                    Button { Task { await playback.previous() } } label: { Label("Previous", systemImage: "backward.end.fill") }
                    Button { Task { await playback.next() } } label: { Label("Next", systemImage: "forward.end.fill") }
                }.font(.caption.weight(.semibold)).foregroundStyle(.white)
            }.padding(.horizontal, 18).padding(.bottom, 30)
        }
        .foregroundStyle(.white)
        .background {
            LinearGradient(colors: [.black.opacity(0.7), .clear, .clear, .black.opacity(0.76)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }

    private var queueSheet: some View {
        NavigationStack {
            List {
                Text("Queue controls use the order supplied by the current catalog result.").font(.footnote).foregroundStyle(.secondary)
                if let current = playback.currentVideo {
                    HStack { VideoArtwork(url: current.thumbnailURL, aspectRatio: 1, radius: 8).frame(width: 54); VStack(alignment: .leading) { Text(current.title).font(.subheadline.bold()); Text("Now playing").font(.caption).foregroundStyle(.secondary) } }
                }
                ForEach(playback.queueVideos.filter { $0.id != playback.currentVideo?.id }) { video in
                    Button { Task { await playback.play(video, queue: playback.queueVideos) }; showQueue = false } label: {
                        HStack { VideoArtwork(url: video.thumbnailURL, aspectRatio: 1, radius: 8).frame(width: 54); Text(video.title).font(.subheadline).lineLimit(2); Spacer() }
                    }.buttonStyle(.plain)
                }
            }
            .navigationTitle("Up Next").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { showQueue = false } } }
        }.presentationDetents([.medium, .large])
    }

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.18)) { controlsVisible.toggle() }
        if controlsVisible { scheduleHide() } else { hideTask?.cancel() }
    }
    private func revealControls() {
        withAnimation(.easeInOut(duration: 0.18)) { controlsVisible = true }
        scheduleHide()
    }
    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.25)) { controlsVisible = false } }
        }
    }
    private func speedLabel(_ value: Float) -> String { value == 1 ? "1×" : "\(value)×" }
    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let value = Int(seconds)
        return value >= 3600 ? String(format: "%d:%02d:%02d", value / 3600, (value / 60) % 60, value % 60)
            : String(format: "%d:%02d", value / 60, value % 60)
    }
}
