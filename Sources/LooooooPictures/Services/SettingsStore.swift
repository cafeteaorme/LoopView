import Combine
import Foundation

/// Shared settings store synchronizing `AppSettings` across all open windows and persisting to UserDefaults.
@MainActor
public final class SettingsStore: ObservableObject {
    public static let shared = SettingsStore()

    @Published public var settings: AppSettings

    private let userDefaults: UserDefaults
    private let storageKey: String

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = "com.ayanamid.loooooopictures.settings.v1",
        l10n: L10n? = nil
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey

        if let data = userDefaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = AppSettings()
        }

        (l10n ?? L10n.shared).setLanguage(self.settings.language)
    }

    public func update(_ mutate: (inout AppSettings) -> Void) {
        let oldLanguage = settings.language
        let oldAppearance = settings.appearance
        let oldTop = settings.alwaysOnTop

        var copy = settings
        mutate(&copy)
        copy.browserSplitRatio = min(max(copy.browserSplitRatio, 0.25), 0.80)
        settings = copy
        persist()

        if settings.language != oldLanguage {
            L10n.shared.setLanguage(settings.language)
        }
        if settings.appearance != oldAppearance {
            NotificationCenter.default.post(name: .looopWindowAppearanceDidChange, object: settings.appearance)
        }
        if settings.alwaysOnTop != oldTop {
            NotificationCenter.default.post(name: .looopAlwaysOnTopDidChange, object: settings.alwaysOnTop)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(settings) {
            userDefaults.set(data, forKey: storageKey)
        }
    }
}
