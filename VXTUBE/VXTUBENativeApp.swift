import SwiftUI

@main
struct VXTUBENativeApp: App {
    var body: some Scene {
        WindowGroup { AppRootView() }
    }
}

struct AppRootView: View {
    @StateObject private var state: AppState
    @StateObject private var settings: AppSettings
    @StateObject private var playback: PlaybackManager
    @StateObject private var downloads: DownloadManager
    @StateObject private var photoAlbums = PhotoAlbumManager()
    @StateObject private var previews = PreviewManager()

    init() {
        let settings = AppSettings()
        let appState = AppState(settings: settings)
        _settings = StateObject(wrappedValue: settings)
        _state = StateObject(wrappedValue: appState)
        _playback = StateObject(wrappedValue: PlaybackManager(catalog: appState.catalog, appState: appState))
        _downloads = StateObject(wrappedValue: DownloadManager(catalog: appState.catalog))
    }

    var body: some View {
        TabView(selection: $state.selectedTab) {
            NavigationStack { HomeView() }
                .tabItem { Label(AppTab.home.title, systemImage: AppTab.home.symbol) }
                .tag(AppTab.home)
            NavigationStack { ReelsView() }
                .tabItem { Label(AppTab.reels.title, systemImage: AppTab.reels.symbol) }
                .tag(AppTab.reels)
            NavigationStack { LibraryView() }
                .tabItem { Label(AppTab.library.title, systemImage: AppTab.library.symbol) }
                .tag(AppTab.library)
            NavigationStack { SettingsView() }
                .tabItem { Label(AppTab.settings.title, systemImage: AppTab.settings.symbol) }
                .tag(AppTab.settings)
        }
        .tint(.accentColor)
        .environmentObject(state)
        .environmentObject(settings)
        .environmentObject(playback)
        .environmentObject(downloads)
        .environmentObject(photoAlbums)
        .environmentObject(previews)
        .preferredColorScheme(settings.preferredColorScheme)
        .fullScreenCover(isPresented: $playback.isFullScreen) {
            VideoPlayerScreen().environmentObject(state).environmentObject(settings).environmentObject(playback).environmentObject(downloads)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if playback.isMiniPlayer { MiniPlayerBar().environmentObject(playback) }
        }
        .overlay(alignment: .top) {
            if let message = state.toastMessage {
                ToastOverlay(message: message).transition(.move(edge: .top).combined(with: .opacity)).zIndex(10)
            }
        }
        .animation(.spring(duration: 0.28), value: state.toastMessage)
        .onChange(of: state.catalogBaseURL()) { _, _ in
            playback.updateCatalog(state.catalog); downloads.updateCatalog(state.catalog)
        }
        .onChange(of: playback.currentVideo?.id) { _, newID in
            if newID != nil { previews.stop() }
        }
        .onChange(of: state.selectedTab) { _, tab in
            if tab == .reels { previews.stop() }
        }
        .onOpenURL { url in handleDeepLink(url) }
    }

    private func handleDeepLink(_ url: URL) {
        guard url.scheme == "vxtube", url.host == "video",
              let videoID = url.pathComponents.last, videoID != "/" else { return }
        Task { @MainActor in
            if let video = state.videos.first(where: { $0.id == videoID }) ?? state.favorites.first(where: { $0.id == videoID }) {
                await playback.play(video, queue: state.videos)
            } else {
                await state.loadHome(reset: true)
                if let video = state.videos.first(where: { $0.id == videoID }) { await playback.play(video, queue: state.videos) }
                else { state.showToast("This video is not available in the current catalog.") }
            }
        }
    }
}
