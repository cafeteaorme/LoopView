import Combine
import Foundation

public extension Notification.Name {
    static let looopLanguageDidChange = Notification.Name("com.ayanamid.loooooopictures.languageDidChange")
}

/// Manages 10-language live localization loaded from `Resources/Locales/<code >.json`.
@MainActor
public final class L10n: ObservableObject {
    public static let shared = L10n()

    @Published public private(set) var selectedLanguage: AppLanguage = .system
    @Published public private(set) var effectiveLocaleCode: String = "en"
    @Published public private(set) var strings: [String: String] = [:]

    private var fallbackStrings: [String: String] = [:]
    private var cache: [String: [String: String]] = [:]

    public init(initialLanguage: AppLanguage = .system) {
        self.fallbackStrings = Self.loadLocaleJSON(code: "en") ?? [:]
        self.cache["en"] = self.fallbackStrings
        setLanguage(initialLanguage, notify: false)
    }

    public func setLanguage(_ language: AppLanguage) {
        setLanguage(language, notify: true)
    }

    private func setLanguage(_ language: AppLanguage, notify: Bool) {
        selectedLanguage = language
        let resolvedCode: String
        switch language {
        case .system:
            resolvedCode = Self.resolveSystemLocaleCode()
        default:
            resolvedCode = language.rawValue
        }

        effectiveLocaleCode = resolvedCode
        if let cached = cache[resolvedCode] {
            strings = cached
        } else if let loaded = Self.loadLocaleJSON(code: resolvedCode) {
            cache[resolvedCode] = loaded
            strings = loaded
        } else {
            strings = fallbackStrings
        }

        if notify {
            NotificationCenter.default.post(name: .looopLanguageDidChange, object: resolvedCode)
        }
    }

    /// Translate a localization key into the currently active language.
    public func t(_ key: String) -> String {
        if let value = strings[key], !value.isEmpty {
            return value
        }
        if let fallback = fallbackStrings[key], !fallback.isEmpty {
            return fallback
        }
        return key
    }

    /// Translate a format string key with arguments.
    public func t(_ key: String, _ args: CVarArg...) -> String {
        let format = t(key)
        guard !args.isEmpty else { return format }
        return String(format: format, locale: Locale(identifier: effectiveLocaleCode), arguments: args)
    }

    /// Load raw dictionary for any supported language code (used for verification & tests).
    public func loadDictionary(for code: String) -> [String: String]? {
        if let cached = cache[code] {
            return cached
        }
        guard let loaded = Self.loadLocaleJSON(code: code) else { return nil }
        cache[code] = loaded
        return loaded
    }

    /// Resolve macOS preferred languages to one of the 10 supported locale codes.
    public static func resolveSystemLocaleCode(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        for raw in preferredLanguages {
            let normalized = raw.lowercased()
            if normalized.hasPrefix("zh") {
                if normalized.contains("hant") || normalized.contains("-tw") || normalized.contains("-hk") || normalized.contains("-mo") {
                    return "zh-Hant"
                }
                return "zh-Hans"
            }
            if normalized.hasPrefix("ja") { return "ja" }
            if normalized.hasPrefix("ko") { return "ko" }
            if normalized.hasPrefix("es") { return "es" }
            if normalized.hasPrefix("fr") { return "fr" }
            if normalized.hasPrefix("de") { return "de" }
            if normalized.hasPrefix("pt") { return "pt" }
            if normalized.hasPrefix("ru") { return "ru" }
            if normalized.hasPrefix("en") { return "en" }
        }
        return "en"
    }

    // MARK: - Bulletproof Resource Resolution

    private static func loadLocaleJSON(code: String) -> [String: String]? {
        let bundleNames = [
            "LooooooPictures_LooooooPicturesCore.bundle",
            "LooooooPicturesCore.bundle"
        ]

        // 1. Inside packaged .app/Contents/Resources/<bundle> or .app/Contents/Resources/Locales/
        // Checked lazily BEFORE touching Bundle.module so packaged .app never hits SwiftPM's fatalError.
        if let resourceURL = Bundle.main.resourceURL {
            for name in bundleNames {
                if let bundle = Bundle(url: resourceURL.appendingPathComponent(name)),
                   let dict = decodeLocale(code: code, from: bundle) {
                    return dict
                }
            }
            let directURL = resourceURL.appendingPathComponent("Locales/\(code).json")
            if let dict = decodeLocale(at: directURL) {
                return dict
            }
        }

        // 2. Inside packaged .app/<bundle>
        let mainBundleURL = Bundle.main.bundleURL
        for name in bundleNames {
            if let bundle = Bundle(url: mainBundleURL.appendingPathComponent(name)),
               let dict = decodeLocale(code: code, from: bundle) {
                return dict
            }
        }

        // 3. SwiftPM Bundle.module (for swift run / swift test / dev builds)
        if let dict = decodeLocale(code: code, from: Bundle.module) {
            return dict
        }

        return nil
    }

    private static func decodeLocale(code: String, from bundle: Bundle) -> [String: String]? {
        if let url = bundle.url(forResource: code, withExtension: "json", subdirectory: "Locales"),
           let dict = decodeLocale(at: url) {
            return dict
        }
        if let url = bundle.url(forResource: code, withExtension: "json"),
           let dict = decodeLocale(at: url) {
            return dict
        }
        return nil
    }

    private static func decodeLocale(at url: URL) -> [String: String]? {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return nil
        }
        return dict
    }
}
