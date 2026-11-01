import SwiftUI
import UIKit

@MainActor
final class AppSettings: ObservableObject {
    @Published var themeMode: AppThemeMode { didSet { UserDefaults.standard.set(themeMode.rawValue, forKey: Keys.theme) } }
    @Published var hapticsEnabled: Bool { didSet { UserDefaults.standard.set(hapticsEnabled, forKey: Keys.haptics) } }
    @Published var autoplayNext: Bool { didSet { UserDefaults.standard.set(autoplayNext, forKey: Keys.autoplay) } }
    @Published var previewSound: Bool { didSet { UserDefaults.standard.set(previewSound, forKey: Keys.previewSound) } }
    @Published var preferredQuality: Int { didSet { UserDefaults.standard.set(preferredQuality, forKey: Keys.quality) } }

    private enum Keys {
        static let theme = "settings_theme_v1"
        static let haptics = "settings_haptics_v1"
        static let autoplay = "settings_autoplay_v1"
        static let previewSound = "settings_preview_sound_v1"
        static let quality = "settings_quality_v1"
    }

    init() {
        themeMode = AppThemeMode(rawValue: UserDefaults.standard.string(forKey: Keys.theme) ?? "system") ?? .system
        hapticsEnabled = UserDefaults.standard.object(forKey: Keys.haptics) as? Bool ?? true
        autoplayNext = UserDefaults.standard.object(forKey: Keys.autoplay) as? Bool ?? true
        previewSound = UserDefaults.standard.object(forKey: Keys.previewSound) as? Bool ?? false
        preferredQuality = UserDefaults.standard.object(forKey: Keys.quality) as? Int ?? 1080
    }

    var preferredColorScheme: ColorScheme? {
        switch themeMode { case .system: nil; case .light: .light; case .dark: .dark }
    }

    func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard hapticsEnabled else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}
