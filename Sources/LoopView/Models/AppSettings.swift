import Foundation

// MARK: - Workspace Mode

public enum AppWorkspaceMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case browser
    case canvas
    case compare

    public var id: String { rawValue }

    public var localizationKey: String {
        "mode.\(rawValue)"
    }

    public var sfSymbolName: String {
        switch self {
        case .browser: return "square.grid.2x2"
        case .canvas: return "rectangle.3.group"
        case .compare: return "rectangle.split.2x1"
        }
    }
}

// MARK: - Compare Layout Mode

public enum CompareLayoutMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case sideBySide
    case splitCurtain

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .sideBySide: return "compare.mode.sideBySide"
        case .splitCurtain: return "compare.mode.splitCurtain"
        }
    }

    public var sfSymbolName: String {
        switch self {
        case .sideBySide: return "rectangle.split.2x1"
        case .splitCurtain: return "slider.horizontal.below.rectangle"
        }
    }
}

// MARK: - Gesture Preset

public enum GesturePreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case macNative
    case modeAdaptive
    case classicWheel

    public var id: String { rawValue }

    public var localizationKey: String {
        "settings.gesture.\(rawValue)"
    }

    public var descriptionKey: String {
        "settings.gesture.\(rawValue).desc"
    }
}

// MARK: - Appearance

public enum AppAppearance: String, CaseIterable, Identifiable, Codable, Sendable {
    case dark
    case light
    case system

    public var id: String { rawValue }

    public var localizationKey: String {
        "settings.appearance.\(rawValue)"
    }
}

// MARK: - Language (10 Languages + System)

public enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case system = "system"
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en = "en"
    case ja = "ja"
    case ko = "ko"
    case es = "es"
    case fr = "fr"
    case de = "de"
    case pt = "pt"
    case ru = "ru"

    public var id: String { rawValue }

    public var nativeDisplayName: String {
        switch self {
        case .system: return "System"
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .en: return "English"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .es: return "Español"
        case .fr: return "Français"
        case .de: return "Deutsch"
        case .pt: return "Português"
        case .ru: return "Русский"
        }
    }

    public static let supportedLocaleCodes: [String] = [
        "zh-Hans", "zh-Hant", "en", "ja", "ko", "es", "fr", "de", "pt", "ru"
    ]
}

// MARK: - Favorite Folder

public struct FavoriteFolder: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var path: String

    public init(id: UUID = UUID(), name: String? = nil, path: String) {
        self.id = id
        self.path = path
        self.name = name ?? URL(fileURLWithPath: path).lastPathComponent
    }

    public var url: URL {
        URL(fileURLWithPath: path)
    }
}

// MARK: - Export Format & Options

public enum ImageExportFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case jpeg
    case png
    case heic
    case tiff

    public var id: String { rawValue }

    public var displayName: String {
        rawValue.uppercased()
    }

    public var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        case .tiff: return "tiff"
        }
    }
}

public struct BatchExportOptions: Sendable, Equatable {
    public var format: ImageExportFormat
    public var quality: Double
    public var maxEdgePixels: Int?
    public var outputDirectory: URL
    public var filenamePrefix: String
    public var filenameSuffix: String
    public var retouchRecipe: RetouchRecipe?

    public init(
        format: ImageExportFormat = .jpeg,
        quality: Double = 0.9,
        maxEdgePixels: Int? = nil,
        outputDirectory: URL,
        filenamePrefix: String = "",
        filenameSuffix: String = "",
        retouchRecipe: RetouchRecipe? = nil
    ) {
        self.format = format
        self.quality = min(max(quality, 0.1), 1.0)
        self.maxEdgePixels = maxEdgePixels
        self.outputDirectory = outputDirectory
        self.filenamePrefix = filenamePrefix
        self.filenameSuffix = filenameSuffix
        self.retouchRecipe = retouchRecipe
    }
}

// MARK: - Browser Layout Mode (v1.2.0)

public enum BrowserLayoutMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case justified
    case uniformGrid
    case masonry

    public var id: String { rawValue }

    public var localizationKey: String {
        "browser.layout.\(rawValue)"
    }

    public var sfSymbolName: String {
        switch self {
        case .justified: return "rectangle.grid.3x2"
        case .uniformGrid: return "square.grid.3x3"
        case .masonry: return "rectangle.split.3x1"
        }
    }
}

// MARK: - App Settings (v1.3.0 backward-compatible Codable)

public struct AppSettings: Codable, Equatable, Sendable {
    public var language: AppLanguage
    public var appearance: AppAppearance
    public var gesturePreset: GesturePreset
    public var invertZoom: Bool
    public var enableTwoFingerRotate: Bool
    public var alwaysOnTop: Bool
    public var showCanvasGrid: Bool
    public var compareSyncZoom: Bool
    public var thumbnailSize: Double
    public var favoriteFolders: [FavoriteFolder]
    public var recentBoardPaths: [String]

    // v1.1.0 Additions
    public var enableTwoFingerDoubleTapRemove: Bool
    public var autoAdvanceOnReview: Bool
    public var autoCheckUpdates: Bool
    public var autoDownloadUpdates: Bool
    public var restoreLastSession: Bool
    public var browserSplitRatio: Double

    // v1.2.0 Additions
    public var browserLayoutMode: BrowserLayoutMode
    public var showBrowserCanvasDock: Bool
    public var recentContainerPaths: [String]

    // v1.3.0 Additions
    public var enableSoundEffects: Bool
    public var soundEffectsVolume: Double
    public var enableUIAnimations: Bool

    // v1.6.0 Additions (Instant Lightbox Preview Mode)
    public var openImageFilesInPreviewMode: Bool
    public var previewAutoResizeWindowOnNavigate: Bool

    public init(
        language: AppLanguage = .system,
        appearance: AppAppearance = .dark,
        gesturePreset: GesturePreset = .macNative,
        invertZoom: Bool = false,
        enableTwoFingerRotate: Bool = true,
        alwaysOnTop: Bool = false,
        showCanvasGrid: Bool = true,
        compareSyncZoom: Bool = true,
        thumbnailSize: Double = 160,
        favoriteFolders: [FavoriteFolder] = [],
        recentBoardPaths: [String] = [],
        enableTwoFingerDoubleTapRemove: Bool = true,
        autoAdvanceOnReview: Bool = false,
        autoCheckUpdates: Bool = true,
        autoDownloadUpdates: Bool = true,
        restoreLastSession: Bool = true,
        browserSplitRatio: Double = 0.58,
        browserLayoutMode: BrowserLayoutMode = .justified,
        showBrowserCanvasDock: Bool = true,
        recentContainerPaths: [String] = [],
        enableSoundEffects: Bool = true,
        soundEffectsVolume: Double = 0.65,
        enableUIAnimations: Bool = true,
        openImageFilesInPreviewMode: Bool = true,
        previewAutoResizeWindowOnNavigate: Bool = false
    ) {
        self.language = language
        self.appearance = appearance
        self.gesturePreset = gesturePreset
        self.invertZoom = invertZoom
        self.enableTwoFingerRotate = enableTwoFingerRotate
        self.alwaysOnTop = alwaysOnTop
        self.showCanvasGrid = showCanvasGrid
        self.compareSyncZoom = compareSyncZoom
        self.thumbnailSize = thumbnailSize
        self.favoriteFolders = favoriteFolders
        self.recentBoardPaths = recentBoardPaths
        self.enableTwoFingerDoubleTapRemove = enableTwoFingerDoubleTapRemove
        self.autoAdvanceOnReview = autoAdvanceOnReview
        self.autoCheckUpdates = autoCheckUpdates
        self.autoDownloadUpdates = autoDownloadUpdates
        self.restoreLastSession = restoreLastSession
        self.browserSplitRatio = min(max(browserSplitRatio, 0.25), 0.80)
        self.browserLayoutMode = browserLayoutMode
        self.showBrowserCanvasDock = showBrowserCanvasDock
        self.recentContainerPaths = recentContainerPaths
        self.enableSoundEffects = enableSoundEffects
        self.soundEffectsVolume = min(max(soundEffectsVolume, 0.0), 1.0)
        self.enableUIAnimations = enableUIAnimations
        self.openImageFilesInPreviewMode = openImageFilesInPreviewMode
        self.previewAutoResizeWindowOnNavigate = previewAutoResizeWindowOnNavigate
    }

    private enum CodingKeys: String, CodingKey {
        case language, appearance, gesturePreset, invertZoom, enableTwoFingerRotate
        case alwaysOnTop, showCanvasGrid, compareSyncZoom, thumbnailSize
        case favoriteFolders, recentBoardPaths
        case enableTwoFingerDoubleTapRemove, autoAdvanceOnReview
        case autoCheckUpdates, autoDownloadUpdates, restoreLastSession, browserSplitRatio
        case browserLayoutMode, showBrowserCanvasDock, recentContainerPaths
        case enableSoundEffects, soundEffectsVolume, enableUIAnimations
        case openImageFilesInPreviewMode, previewAutoResizeWindowOnNavigate
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .system
        self.appearance = try c.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? .dark
        self.gesturePreset = try c.decodeIfPresent(GesturePreset.self, forKey: .gesturePreset) ?? .macNative
        self.invertZoom = try c.decodeIfPresent(Bool.self, forKey: .invertZoom) ?? false
        self.enableTwoFingerRotate = try c.decodeIfPresent(Bool.self, forKey: .enableTwoFingerRotate) ?? true
        self.alwaysOnTop = try c.decodeIfPresent(Bool.self, forKey: .alwaysOnTop) ?? false
        self.showCanvasGrid = try c.decodeIfPresent(Bool.self, forKey: .showCanvasGrid) ?? true
        self.compareSyncZoom = try c.decodeIfPresent(Bool.self, forKey: .compareSyncZoom) ?? true
        self.thumbnailSize = try c.decodeIfPresent(Double.self, forKey: .thumbnailSize) ?? 160
        self.favoriteFolders = try c.decodeIfPresent([FavoriteFolder].self, forKey: .favoriteFolders) ?? []
        self.recentBoardPaths = try c.decodeIfPresent([String].self, forKey: .recentBoardPaths) ?? []
        self.enableTwoFingerDoubleTapRemove = try c.decodeIfPresent(Bool.self, forKey: .enableTwoFingerDoubleTapRemove) ?? true
        self.autoAdvanceOnReview = try c.decodeIfPresent(Bool.self, forKey: .autoAdvanceOnReview) ?? false
        self.autoCheckUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? true
        self.autoDownloadUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoDownloadUpdates) ?? true
        self.restoreLastSession = try c.decodeIfPresent(Bool.self, forKey: .restoreLastSession) ?? true
        let ratio = try c.decodeIfPresent(Double.self, forKey: .browserSplitRatio) ?? 0.58
        self.browserSplitRatio = min(max(ratio, 0.25), 0.80)
        self.browserLayoutMode = try c.decodeIfPresent(BrowserLayoutMode.self, forKey: .browserLayoutMode) ?? .justified
        self.showBrowserCanvasDock = try c.decodeIfPresent(Bool.self, forKey: .showBrowserCanvasDock) ?? true
        self.recentContainerPaths = try c.decodeIfPresent([String].self, forKey: .recentContainerPaths) ?? []
        self.enableSoundEffects = try c.decodeIfPresent(Bool.self, forKey: .enableSoundEffects) ?? true
        let vol = try c.decodeIfPresent(Double.self, forKey: .soundEffectsVolume) ?? 0.65
        self.soundEffectsVolume = min(max(vol, 0.0), 1.0)
        self.enableUIAnimations = try c.decodeIfPresent(Bool.self, forKey: .enableUIAnimations) ?? true
        self.openImageFilesInPreviewMode = try c.decodeIfPresent(Bool.self, forKey: .openImageFilesInPreviewMode) ?? true
        self.previewAutoResizeWindowOnNavigate = try c.decodeIfPresent(Bool.self, forKey: .previewAutoResizeWindowOnNavigate) ?? false
    }
}
