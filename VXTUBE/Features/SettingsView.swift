import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var downloads: DownloadManager
    @State private var catalogURL = ""
    @State private var sourceStatus: String?
    @State private var sourceError: String?
    @State private var showClearHistory = false
    @State private var showClearDownloads = false
    @State private var showClearFavorites = false

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $settings.themeMode) {
                    ForEach(AppThemeMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                Toggle("Haptic feedback", isOn: $settings.hapticsEnabled)
            }

            Section("Playback") {
                Toggle("Autoplay next video", isOn: $settings.autoplayNext)
                Toggle("Preview sound", isOn: $settings.previewSound)
                Picker("Preferred quality", selection: $settings.preferredQuality) {
                    Text("Auto").tag(0); Text("720p").tag(720); Text("1080p").tag(1080); Text("1440p").tag(1440); Text("2160p").tag(2160)
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Catalog API").font(.headline)
                    TextField("https://your-catalog.example/api", text: $catalogURL)
                        .textInputAutocapitalization(.never).keyboardType(.URL).autocorrectionDisabled()
                    Button("Connect catalog") { configureCatalog() }
                        .buttonStyle(.borderedProminent).disabled(catalogURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let sourceStatus { Text(sourceStatus).font(.caption).foregroundStyle(.green) }
                    if let sourceError { Text(sourceError).font(.caption).foregroundStyle(.red) }
                    Text("The original Flutter archive used source-specific site scraping and feed endpoints. This native app accepts a neutral JSON catalog API; no third-party media endpoint is embedded.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical, 4)
            } header: { Text("Content source") }

            Section("Storage & Privacy") {
                LabeledContent("Completed downloads", value: "\(downloads.completedCount)")
                LabeledContent("Downloaded data", value: ByteCountFormatter.string(fromByteCount: downloads.totalBytes, countStyle: .file))
                Button("Clear watch history", role: .destructive) { showClearHistory = true }
                Button("Clear favorites", role: .destructive) { showClearFavorites = true }
                Button("Remove all downloads", role: .destructive) { showClearDownloads = true }
            }

            Section("About") {
                LabeledContent("Application", value: "VXTUBE Native")
                LabeledContent("UI", value: "SwiftUI")
                LabeledContent("Playback", value: "AVKit / AVPlayer")
                LabeledContent("Minimum iOS", value: "17.0")
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.large)
        .onAppear { catalogURL = state.catalogBaseURL() }
        .confirmationDialog("Clear viewing history?", isPresented: $showClearHistory, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { state.clearHistory(); state.showToast("History cleared") }
        }
        .confirmationDialog("Clear all favorites?", isPresented: $showClearFavorites, titleVisibility: .visible) {
            Button("Clear Favorites", role: .destructive) {
                for video in state.favorites { state.toggleFavorite(video) }
                state.showToast("Favorites cleared")
            }
        }
        .confirmationDialog("Remove all downloads?", isPresented: $showClearDownloads, titleVisibility: .visible) {
            Button("Remove Downloads", role: .destructive) { downloads.removeAll(); state.showToast("Downloads removed") }
        }
    }

    private func configureCatalog() {
        do {
            try state.configureCatalog(catalogURL)
            downloads.updateCatalog(state.catalog)
            sourceStatus = "Catalog URL saved. Refresh Home to load the feed."
            sourceError = nil
            state.showToast("Catalog configured")
        } catch { sourceError = error.localizedDescription; sourceStatus = nil }
    }
}
