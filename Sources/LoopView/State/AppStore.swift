import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

public extension Notification.Name {
    static let looopWindowAppearanceDidChange = Notification.Name("com.ayanamid.loopview.windowAppearanceDidChange")
    static let looopAlwaysOnTopDidChange = Notification.Name("com.ayanamid.loopview.alwaysOnTopDidChange")
}

public enum BrowserSelectionMode: Sendable {
    case replace
    case toggle
    case range
}

public enum PreviewEntryOrigin: String, Codable, Sendable {
    case finderLaunch
    case browserGrid
}

/// Central reactive application store. Multi-window ready: each window can hold its own `AppStore()`
/// while sharing `SettingsStore`, `L10n`, `ShortcutManager`, `UpdateService`, `ImageLoaderService`, `ReviewStore`, and `SessionStore`.
@MainActor
public final class AppStore: ObservableObject {
    public static let shared = AppStore(isPrimaryWindow: true)

    // MARK: - Services
    public let imageLoader: ImageLoaderService
    public let archiveService: ArchiveService
    public let reviewStore: ReviewStore
    public let boardStore: CanvasBoardStore
    public let editService: ImageEditService
    public let l10n: L10n
    public let settingsStore: SettingsStore
    public let shortcutManager: ShortcutManager
    public let updateService: UpdateService
    public let sessionStore: SessionStore
    public let soundService: SoundEffectService
    public let defaultViewerService: DefaultViewerService
    public let folderScanner: FolderScannerService
    public let retouchStore: RetouchPresetStore
    public let retouchEngine: RetouchEngine
    public let magicEraserEngine: MagicEraserEngine
    public let magicEraserModelManager: MagicEraserModelManager
    public let visionService: VisionStudioService
    public let isPrimaryWindow: Bool

    // MARK: - Decoupled High-Frequency Live State (Never forwarded into AppStore.objectWillChange)
    public let hudState = LiveHUDState()
    public let inspectorState = InspectorLiveState()

    // MARK: - Workspace & Browser State
    @Published public var workspaceMode: AppWorkspaceMode = .browser {
        didSet {
            if workspaceMode != oldValue {
                if workspaceMode != .canvas {
                    canvasQuickPeekItemID = nil
                    if isCanvasPureFullscreen {
                        isCanvasPureFullscreen = false
                    }
                }
                refreshActiveInspectorData()
                scheduleSessionSave()
            }
        }
    }
    @Published public var isCanvasPureFullscreen: Bool = false
    @Published public var pendingLargeFolderAlert: FolderScanSummary?

    // MARK: - Instant Lightbox Preview Mode State (v1.6.0)
    @Published public var isPreviewMode: Bool = false
    @Published public var previewOrigin: PreviewEntryOrigin = .browserGrid
    @Published public var showPreviewFilmstrip: Bool = false
    @Published public var showPreviewInfoHUD: Bool = false {
        didSet {
            if showPreviewInfoHUD && !oldValue {
                refreshActiveInspectorData()
            } else if !showPreviewInfoHUD && !showInspector {
                inspectorTask?.cancel()
            }
        }
    }
    @Published public var previewAspectFitTrigger: Int = 0
    @Published public var previewCloseWindowTrigger: Int = 0
    @Published public var previewToggle100Trigger: Int = 0
    @Published public var previewResetFitTrigger: Int = 0
    @Published public var previewRotateCWTrigger: Int = 0
    @Published public var previewRotateCCWTrigger: Int = 0
    @Published public var previewZoomStepTrigger: (id: Int, factor: CGFloat) = (0, 1.0)
    // Preview Mirror Flip, Precision Loupe, Slideshow, Animation Controls & Inline Rename (v2.0.0)
    @Published public var previewFlipHorizontal: Bool = false
    @Published public var previewFlipVertical: Bool = false
    @Published public var previewLoupeActive: Bool = false
    @Published public var isSlideshowRunning: Bool = false
    @Published public var slideshowIntervalSeconds: Double = 3.0
    @Published public var slideshowShuffle: Bool = false
    @Published public var renameTargetItem: MediaItem?
    @Published public var animationTogglePlayTrigger: Int = 0
    @Published public var animationStepTrigger: (id: Int, delta: Int) = (0, 0)
    @Published public var animationSeekTrigger: (id: Int, frame: Int) = (0, 0)
    @Published public var animationSpeedMultiplier: Double = 1.0
    @Published public var animationExportFrameTrigger: Int = 0
    @Published public var isVisionProcessing: Bool = false
    @Published public var currentContainerURL: URL? {
        didSet {
            if currentContainerURL != oldValue {
                scheduleSessionSave()
            }
        }
    }
    @Published public var isArchiveContainer: Bool = false
    @Published public var allItems: [MediaItem] = []
    @Published public var filteredItems: [MediaItem] = []
    @Published public var selectedItemIDs: Set<String> = []
    @Published public var selectionAnchorID: String?
    @Published public var activeItemID: String? {
        didSet {
            if activeItemID != oldValue {
                previewFlipHorizontal = false
                previewFlipVertical = false
                scheduleActiveItemSideEffects()
                scheduleSessionSave()
                if isPreviewMode && previewOrigin == .finderLaunch && settings.previewAutoResizeWindowOnNavigate {
                    previewAspectFitTrigger += 1
                }
            }
        }
    }
    @Published public var isSinglePreviewExpanded: Bool = false
    @Published public var isLoadingFolder: Bool = false

    // MARK: - Filters & Sort
    @Published public var filterStatus: BrowserFilterStatus = .all { didSet { applyFilters() } }
    @Published public var filterMinRating: Int = 0 { didSet { applyFilters() } }
    @Published public var filterColor: BrowserColorFilter = .all { didSet { applyFilters() } }
    @Published public var searchQuery: String = "" { didSet { applyFilters() } }
    @Published public var sortOrder: BrowserSortOrder = .nameAsc { didSet { applyFilters() } }

    /// Backward-compatible bridge for legacy callers/tests (`ColorTag.none` maps to `.all`).
    public var filterColorTag: ColorTag {
        get { filterColor.colorTag ?? .none }
        set { filterColor = BrowserColorFilter(legacyTag: newValue) }
    }

    // MARK: - Inspector, View Flags & Modals
    @Published public var showInspector: Bool = true {
        didSet {
            if showInspector && !oldValue {
                refreshActiveInspectorData()
            } else if !showInspector {
                inspectorTask?.cancel()
            }
        }
    }
    @Published public var showSettingsSheet: Bool = false
    @Published public var cropTargetItem: MediaItem? {
        didSet {
            let shouldShow = cropTargetItem != nil
            if showCropSheet != shouldShow {
                showCropSheet = shouldShow
            }
        }
    }
    @Published public var showCropSheet: Bool = false {
        didSet {
            if showCropSheet {
                if cropTargetItem == nil {
                    if let target = inspectedMediaItem ?? activeItem {
                        cropTargetItem = target
                    } else {
                        showCropSheet = false
                    }
                }
            } else if cropTargetItem != nil {
                cropTargetItem = nil
            }
        }
    }
    @Published public var retouchTargetItem: MediaItem?
    @Published public var batchExportApplyRetouchByDefault: Bool = false
    @Published public var showBatchExportSheet: Bool = false
    @Published public var showHelpGuideSheet: Bool = false
    @Published public var showAboutUpdateSheet: Bool = false
    @Published public var isGrayscalePreview: Bool = false
    @Published public var isColorPickerActive: Bool = false
    @Published public var settings: AppSettings
    @Published public var errorMessage: String?

    // Backward-compatible computed delegates into decoupled `hudState` & `inspectorState`
    // (mutations never trigger `AppStore.objectWillChange`).
    public var isCanvasImporting: Bool {
        get { hudState.isCanvasImporting }
        set { hudState.isCanvasImporting = newValue }
    }
    public var loadingMessage: String? {
        get { hudState.loadingMessage }
        set { hudState.loadingMessage = newValue }
    }
    public var toastMessage: String? {
        get { hudState.toastMessage }
        set { hudState.toastMessage = newValue }
    }
    public var toastCanUndo: Bool {
        get { hudState.toastCanUndo }
        set { hudState.toastCanUndo = newValue }
    }
    public var toastUndoLabel: String? {
        get { hudState.toastUndoLabel }
        set { hudState.toastUndoLabel = newValue }
    }
    public var toastUndoAction: (() -> Void)? {
        get { hudState.toastUndoAction }
        set { hudState.toastUndoAction = newValue }
    }
    public var canvasZoomPercent: Int {
        get { hudState.canvasZoomPercent }
        set { hudState.canvasZoomPercent = newValue }
    }
    public var compareZoomPercent: Int {
        get { hudState.compareZoomPercent }
        set { hudState.compareZoomPercent = newValue }
    }
    public var previewZoomPercent: Int {
        get { hudState.previewZoomPercent }
        set { hudState.previewZoomPercent = newValue }
    }
    public var pickedColor: PickedColor? {
        get { inspectorState.pickedColor }
        set { inspectorState.pickedColor = newValue }
    }
    public var activeMetadata: ImageMetadata? {
        get { inspectorState.activeMetadata }
        set { inspectorState.activeMetadata = newValue }
    }
    public var activeHistogram: ImageHistogram {
        get { inspectorState.activeHistogram }
        set { inspectorState.activeHistogram = newValue }
    }

    // MARK: - Canvas State
    @Published public var board: CanvasBoardDocument = CanvasBoardDocument()
    @Published public var currentBoardURL: URL?
    @Published public var selectedCanvasItemIDs: Set<UUID> = [] {
        didSet {
            if selectedCanvasItemIDs != oldValue, workspaceMode == .canvas {
                refreshActiveInspectorData()
            }
        }
    }
    @Published public var canvasFitSceneTrigger: Int = 0
    @Published public var canvasResetZoomTrigger: Int = 0
    @Published public var canvasQuickPeekItemID: UUID?
    @Published public private(set) var canUndoCanvas: Bool = false
    @Published public private(set) var canRedoCanvas: Bool = false

    // MARK: - Compare State
    @Published public var compareLeftItem: MediaItem? {
        didSet {
            if compareLeftItem?.id != oldValue?.id, workspaceMode == .compare {
                refreshActiveInspectorData()
            }
        }
    }
    @Published public var compareRightItem: MediaItem?
    @Published public var compareLayoutMode: CompareLayoutMode = .sideBySide
    @Published public var compareCurtainPosition: Double = 0.5
    @Published public var compareResetViewTrigger: Int = 0

    // MARK: - Internals
    private var inspectorTask: Task<Void, Never>?
    private var activeItemSideEffectTask: Task<Void, Never>?
    private var toastDismissTask: Task<Void, Never>?
    private var previewFlashTask: Task<Void, Never>?
    private var slideshowTask: Task<Void, Never>?
    private var sessionSaveTask: Task<Void, Never>?
    private var canvasAutosaveTask: Task<Void, Never>?
    private var containerLoadTask: Task<Void, Never>?
    private var containerLoadToken: UInt64 = 0
    private var lastCanvasAddSignature: (keys: [String], timestamp: CFAbsoluteTime)?
    private var cancellables = Set<AnyCancellable>()
    private var hasAttemptedSessionRestore: Bool = false

    // MARK: - Computed Helpers

    /// Master animation gate combining user setting and macOS Reduce Motion accessibility preference.
    public var animationsEnabled: Bool {
        settings.enableUIAnimations && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    public var activeItem: MediaItem? {
        if let id = activeItemID, let found = allItems.first(where: { $0.id == id }) {
            return found
        }
        return filteredItems.first
    }

    public var selectedItems: [MediaItem] {
        let lookup = Set(selectedItemIDs)
        let matches = filteredItems.filter { lookup.contains($0.id) }
        if !matches.isEmpty { return matches }
        if let active = activeItem { return [active] }
        return []
    }

    public var pickedColorHex: String? {
        pickedColor?.hexString
    }

    public var selectedCanvasItems: [CanvasItem] {
        board.items.filter { selectedCanvasItemIDs.contains($0.id) }
    }

    /// Context-aware media item displayed in the Inspector panel across Browser, Canvas, and Compare modes.
    public var inspectedMediaItem: MediaItem? {
        switch workspaceMode {
        case .canvas:
            guard let topSelected = board.items
                .filter({ selectedCanvasItemIDs.contains($0.id) })
                .max(by: { $0.zIndex < $1.zIndex }) else {
                return nil
            }
            let key = topSelected.source.canonicalKey
            if let existing = allItems.first(where: { $0.id == key }) {
                return existing
            }
            let size: CGSize? = (topSelected.naturalWidth > 0 && topSelected.naturalHeight > 0)
                ? CGSize(width: topSelected.naturalWidth, height: topSelected.naturalHeight)
                : nil
            return MediaItem(
                source: topSelected.source,
                name: topSelected.displayName,
                fileSize: topSelected.fileSize,
                modifiedDate: nil,
                pixelSize: size,
                review: reviewStore.metadata(for: topSelected.source)
            )
        case .compare:
            return compareLeftItem ?? activeItem
        case .browser:
            return activeItem
        }
    }

    public var canvasQuickPeekItem: CanvasItem? {
        guard let id = canvasQuickPeekItemID else { return nil }
        return board.items.first(where: { $0.id == id })
    }

    public var approvedCount: Int {
        allItems.filter { $0.review.status == .approved }.count
    }

    public var rejectedCount: Int {
        allItems.filter { $0.review.status == .rejected }.count
    }

    public var maybeCount: Int {
        allItems.filter { $0.review.status == .maybe }.count
    }

    // MARK: - Init

    public init(
        imageLoader: ImageLoaderService = .shared,
        archiveService: ArchiveService = .shared,
        reviewStore: ReviewStore = .shared,
        boardStore: CanvasBoardStore? = nil,
        editService: ImageEditService = .shared,
        l10n: L10n? = nil,
        settingsStore: SettingsStore? = nil,
        shortcutManager: ShortcutManager? = nil,
        updateService: UpdateService? = nil,
        sessionStore: SessionStore = .shared,
        soundService: SoundEffectService? = nil,
        defaultViewerService: DefaultViewerService? = nil,
        folderScanner: FolderScannerService = .shared,
        retouchStore: RetouchPresetStore? = nil,
        retouchEngine: RetouchEngine = .shared,
        magicEraserEngine: MagicEraserEngine = .shared,
        magicEraserModelManager: MagicEraserModelManager? = nil,
        isPrimaryWindow: Bool = false
    ) {
        let resolvedL10n = l10n ?? L10n.shared
        let resolvedSettingsStore = settingsStore ?? SettingsStore.shared
        let resolvedShortcutManager = shortcutManager ?? ShortcutManager.shared
        let resolvedUpdateService = updateService ?? UpdateService.shared
        let resolvedSoundService = soundService ?? SoundEffectService.shared
        let resolvedDefaultViewerService = defaultViewerService ?? DefaultViewerService.shared
        let resolvedRetouchStore = retouchStore ?? RetouchPresetStore.shared
        let resolvedEraserModelManager = magicEraserModelManager ?? MagicEraserModelManager.shared

        self.imageLoader = imageLoader
        self.archiveService = archiveService
        self.reviewStore = reviewStore
        // Independent undo/redo history per window unless explicitly injected
        self.boardStore = boardStore ?? (isPrimaryWindow ? CanvasBoardStore.shared : CanvasBoardStore())
        self.editService = editService
        self.l10n = resolvedL10n
        self.settingsStore = resolvedSettingsStore
        self.shortcutManager = resolvedShortcutManager
        self.updateService = resolvedUpdateService
        self.sessionStore = sessionStore
        self.soundService = resolvedSoundService
        self.defaultViewerService = resolvedDefaultViewerService
        self.folderScanner = folderScanner
        self.retouchStore = resolvedRetouchStore
        self.retouchEngine = retouchEngine
        self.magicEraserEngine = magicEraserEngine
        self.magicEraserModelManager = resolvedEraserModelManager
        self.visionService = VisionStudioService.shared
        self.isPrimaryWindow = isPrimaryWindow
        self.settings = resolvedSettingsStore.settings

        // Sync global settings across all windows
        resolvedSettingsStore.$settings
            .receive(on: DispatchQueue.main)
            .sink { [weak self] updated in
                guard let self else { return }
                if self.settings != updated {
                    self.settings = updated
                }
            }
            .store(in: &cancellables)

        // Forward localization updates so SwiftUI views observing AppStore refresh immediately
        resolvedL10n.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        // Forward shortcut changes for live badge refresh
        resolvedShortcutManager.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
        // Note: updateService.objectWillChange is intentionally NOT forwarded into AppStore
        // so download progress never triggers full-window or NSView redraw storms.
    }

    public func openCropSheet(for item: MediaItem? = nil) {
        guard let target = item ?? inspectedMediaItem ?? activeItem else { return }
        cropTargetItem = target
    }

    public func openRetouchSheet(for item: MediaItem? = nil) {
        guard let target = item ?? inspectedMediaItem ?? activeItem ?? filteredItems.first else { return }
        retouchTargetItem = target
        // Open independent resizable native macOS Retouch Studio window (skip GUI window creation in headless unit tests)
        if NSApp != nil && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            RetouchStudioWindowController.shared.open(store: self, item: target)
        }
    }

    public func openBatchExportSheet(applyRetouch: Bool = false) {
        batchExportApplyRetouchByDefault = applyRetouch
        showBatchExportSheet = true
    }

    public func toggleCanvasPureFullscreen() {
        if isCanvasPureFullscreen {
            isCanvasPureFullscreen = false
        } else {
            if workspaceMode != .canvas {
                workspaceMode = .canvas
            }
            isCanvasPureFullscreen = true
        }
    }

    public func exitCanvasPureFullscreen() {
        if isCanvasPureFullscreen {
            isCanvasPureFullscreen = false
        }
    }

    // MARK: - Instant Lightbox Preview Mode (v1.6.0)

    /// Pure aspect-ratio window sizing helper bounded inside 42%...84% of `visibleFrame`
    /// (minimum `420x320`, never exceeding 88% of visible frame; preserves landscape/portrait/square proportions).
    public nonisolated static func computeAspectFittedWindowSize(imageSize: CGSize, visibleFrame: CGRect) -> CGSize {
        let minFloorW: CGFloat = 420
        let minFloorH: CGFloat = 320
        let hardMaxW = max(minFloorW, (visibleFrame.width * 0.84).rounded(.down))
        let hardMaxH = max(minFloorH, (visibleFrame.height * 0.84).rounded(.down))
        let minTargetW = max(minFloorW, (visibleFrame.width * 0.42).rounded(.up))
        let minTargetH = max(minFloorH, (visibleFrame.height * 0.42).rounded(.up))

        guard imageSize.width > 0, imageSize.height > 0 else {
            return CGSize(
                width: min(max(960, minTargetW), hardMaxW),
                height: min(max(680, minTargetH), hardMaxH)
            )
        }

        var w = imageSize.width
        var h = imageSize.height

        // 1. Scale down to fit cleanly inside 84% of visibleFrame preserving exact aspect ratio
        if w > hardMaxW || h > hardMaxH {
            let downScale = min(hardMaxW / w, hardMaxH / h)
            w *= downScale
            h *= downScale
        }

        // 2. Scale up small images preserving exact aspect ratio so the window lands comfortably in 42%...72%
        if w < minTargetW && h < minTargetH {
            let comfortMaxW = max(minTargetW, visibleFrame.width * 0.68)
            let comfortMaxH = max(minTargetH, visibleFrame.height * 0.68)
            let upScale = min(comfortMaxW / w, comfortMaxH / h, hardMaxW / w, hardMaxH / h)
            if upScale > 1.0 {
                w *= upScale
                h *= upScale
            }
        }

        // 3. Enforce absolute floor (420x320) & ceiling (<= 84% visibleFrame) for extreme aspect ratios
        let finalW = min(max(w.rounded(), minFloorW), hardMaxW)
        let finalH = min(max(h.rounded(), minFloorH), hardMaxH)
        return CGSize(width: finalW, height: finalH)
    }

    public func enterPreviewMode(for item: MediaItem? = nil, origin: PreviewEntryOrigin = .browserGrid) {
        if let item {
            selectItem(item, mode: .replace)
        }
        previewOrigin = origin
        isPreviewMode = true
        hudState.previewZoomPercent = 100
        if origin == .finderLaunch {
            previewAspectFitTrigger += 1
        }
    }

    public func exitPreviewMode() {
        stopSlideshow()
        previewLoupeActive = false
        guard isPreviewMode else { return }
        if previewOrigin == .finderLaunch {
            previewCloseWindowTrigger += 1
        } else {
            isPreviewMode = false
            showPreviewFilmstrip = false
            showPreviewInfoHUD = false
        }
    }

    public func expandPreviewToWorkspace() {
        stopSlideshow()
        previewLoupeActive = false
        isPreviewMode = false
        previewOrigin = .browserGrid
        showPreviewFilmstrip = false
        showPreviewInfoHUD = false
        workspaceMode = .browser
    }

    // MARK: - Preview Zoom, Flip, Loupe & Slideshow (v2.0.0)

    public func triggerPreviewZoomIn() {
        previewZoomStepTrigger = (previewZoomStepTrigger.id + 1, 1.35)
    }

    public func triggerPreviewZoomOut() {
        previewZoomStepTrigger = (previewZoomStepTrigger.id + 1, 1.0 / 1.35)
    }

    public func togglePreviewFlipHorizontal() {
        previewFlipHorizontal.toggle()
        if isPreviewMode {
            showPreviewReviewFlash(PreviewReviewFlash(
                id: UUID(),
                symbolName: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                labelKey: "preview.flipHorizontal",
                accentHex: "#38BDF8"
            ))
        }
    }

    public func togglePreviewFlipVertical() {
        previewFlipVertical.toggle()
        if isPreviewMode {
            showPreviewReviewFlash(PreviewReviewFlash(
                id: UUID(),
                symbolName: "arrow.up.and.down.righttriangle.up.righttriangle.down",
                labelKey: "preview.flipVertical",
                accentHex: "#38BDF8"
            ))
        }
    }

    public func resetPreviewFlip() {
        previewFlipHorizontal = false
        previewFlipVertical = false
    }

    public func togglePreviewLoupe() {
        previewLoupeActive.toggle()
        if previewLoupeActive && isColorPickerActive {
            isColorPickerActive = false
        }
    }

    public func startSlideshow() {
        guard !filteredItems.isEmpty else { return }
        if !isPreviewMode {
            enterPreviewMode(for: activeItem ?? filteredItems.first, origin: .browserGrid)
        }
        isSlideshowRunning = true
        scheduleSlideshowLoop()
    }

    public func stopSlideshow() {
        slideshowTask?.cancel()
        slideshowTask = nil
        if isSlideshowRunning {
            isSlideshowRunning = false
        }
    }

    public func toggleSlideshow() {
        if isSlideshowRunning {
            stopSlideshow()
        } else {
            startSlideshow()
        }
    }

    public func setSlideshowInterval(_ seconds: Double) {
        slideshowIntervalSeconds = min(max(seconds, 1.0), 15.0)
        if isSlideshowRunning {
            scheduleSlideshowLoop()
        }
    }

    public func toggleSlideshowShuffle() {
        slideshowShuffle.toggle()
    }

    private func scheduleSlideshowLoop() {
        slideshowTask?.cancel()
        slideshowTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isSlideshowRunning else { return }
                let delayNs = UInt64(max(self.slideshowIntervalSeconds, 1.0) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, self.isSlideshowRunning else { return }
                guard self.filteredItems.count > 1 else {
                    self.stopSlideshow()
                    return
                }
                if self.slideshowShuffle {
                    let candidates = self.filteredItems.filter { $0.id != self.activeItemID }
                    if let next = candidates.randomElement() {
                        self.selectItem(next, mode: .replace)
                    }
                } else {
                    let currentIdx = self.filteredItems.firstIndex(where: { $0.id == self.activeItemID }) ?? -1
                    let nextIdx = (currentIdx + 1) % self.filteredItems.count
                    self.selectItem(self.filteredItems[nextIdx], mode: .replace)
                }
            }
        }
    }

    // MARK: - Preview Context Menu Actions: Copy, Convert, EXIF Strip, Vision AI, Wallpaper, Open With & Rename (v2.0.0)

    public func copyImageBitmap(for item: MediaItem) {
        let loader = imageLoader
        let source = item.source
        Task {
            guard let cg = await loader.loadCGImage(for: source, maxPixelSize: nil) else {
                showToast(l10n.t("toast.actionFailed"))
                return
            }
            _ = VisionStudioService.copyImageToPasteboard(cg)
            showToast(l10n.t("toast.copiedImage"))
        }
    }

    public func copyFileReference(for item: MediaItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let url = item.source.fileURL {
            pb.writeObjects([url as NSURL])
            showToast(l10n.t("toast.copiedFile"))
        } else {
            copyImageBitmap(for: item)
        }
    }

    public func copyFilePath(for item: MediaItem) {
        let path: String
        switch item.source {
        case .file(let url):
            path = url.path
        case .archiveEntry(let archiveURL, let entryPath):
            path = "\(archiveURL.path) :: \(entryPath)"
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(path, forType: .string)
        showToast(l10n.t("toast.copiedPath"))
    }

    public func copySubjectCutout(for item: MediaItem) {
        guard !isVisionProcessing else { return }
        isVisionProcessing = true
        let loader = imageLoader
        let vision = visionService
        let source = item.source
        Task {
            defer { isVisionProcessing = false }
            do {
                guard let cg = await loader.loadCGImage(for: source, maxPixelSize: nil) else {
                    throw VisionStudioError.failedToLoadImage
                }
                let subject = try await vision.extractSubject(from: cg)
                _ = VisionStudioService.copyImageToPasteboard(subject)
                soundService.play(.approve)
                showToast(l10n.t("toast.subjectCopied"))
            } catch {
                showToast(l10n.t("toast.subjectNotFound"))
            }
        }
    }

    public func exportSubjectCutoutPNG(for item: MediaItem) {
        guard !isVisionProcessing else { return }
        isVisionProcessing = true
        let loader = imageLoader
        let vision = visionService
        let edit = editService
        let source = item.source
        Task {
            defer { isVisionProcessing = false }
            do {
                guard let cg = await loader.loadCGImage(for: source, maxPixelSize: nil) else {
                    throw VisionStudioError.failedToLoadImage
                }
                let subject = try await vision.extractSubject(from: cg)
                let outURL = try edit.saveSubjectCutoutPNG(for: item, subjectImage: subject)
                soundService.play(.approve)
                insertSavedSiblingFileIfInCurrentFolder(outURL)
                showToast(
                    l10n.t("toast.savedCopy", outURL.lastPathComponent),
                    canUndo: true,
                    undoLabel: l10n.t("browser.context.revealInFinder")
                ) {
                    NSWorkspace.shared.activateFileViewerSelecting([outURL])
                }
            } catch {
                showToast(l10n.t("toast.subjectNotFound"))
            }
        }
    }

    public func copyRecognizedTextOCR(for item: MediaItem) {
        guard !isVisionProcessing else { return }
        isVisionProcessing = true
        let loader = imageLoader
        let vision = visionService
        let source = item.source
        Task {
            defer { isVisionProcessing = false }
            do {
                guard let cg = await loader.loadCGImage(for: source, maxPixelSize: nil) else {
                    throw VisionStudioError.failedToLoadImage
                }
                let text = try await vision.recognizeText(in: cg)
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(text, forType: .string)
                soundService.play(.approve)
                showToast(l10n.t("toast.ocrCopied", text.count))
            } catch {
                showToast(l10n.t("toast.ocrNoText"))
            }
        }
    }

    public func quickConvertItem(_ item: MediaItem, to format: ImageExportFormat, promptSaveAs: Bool = false) {
        var explicitDest: URL?
        if promptSaveAs {
            let suggested = editService.uniqueSiblingURL(for: item, newExtension: format.fileExtension)
            let panel = NSSavePanel()
            panel.directoryURL = suggested.deletingLastPathComponent()
            panel.nameFieldStringValue = suggested.lastPathComponent
            panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
            panel.prompt = l10n.t("context.convert.saveAs")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            explicitDest = url
        }

        let edit = editService
        Task {
            do {
                let outURL = try await edit.quickConvert(item: item, to: format, destinationURL: explicitDest)
                soundService.play(.approve)
                insertSavedSiblingFileIfInCurrentFolder(outURL)
                showToast(
                    l10n.t("toast.convertedFile", outURL.lastPathComponent),
                    canUndo: true,
                    undoLabel: l10n.t("browser.context.revealInFinder")
                ) {
                    NSWorkspace.shared.activateFileViewerSelecting([outURL])
                }
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    public func stripMetadataForItem(_ item: MediaItem) {
        let edit = editService
        Task {
            do {
                let outURL = try await edit.stripMetadataCopy(item: item)
                soundService.play(.approve)
                insertSavedSiblingFileIfInCurrentFolder(outURL)
                showToast(
                    l10n.t("toast.metadataStripped", outURL.lastPathComponent),
                    canUndo: true,
                    undoLabel: l10n.t("browser.context.revealInFinder")
                ) {
                    NSWorkspace.shared.activateFileViewerSelecting([outURL])
                }
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    public func exportAnimationFrame(for item: MediaItem, frameIndex: Int, image: CGImage) {
        do {
            let outURL = try editService.saveAnimationFramePNG(for: item, frameIndex: frameIndex, frameImage: image)
            soundService.play(.approve)
            insertSavedSiblingFileIfInCurrentFolder(outURL)
            showToast(
                l10n.t("toast.savedCopy", outURL.lastPathComponent),
                canUndo: true,
                undoLabel: l10n.t("browser.context.revealInFinder")
            ) {
                NSWorkspace.shared.activateFileViewerSelecting([outURL])
            }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func setAsDesktopWallpaper(_ item: MediaItem) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        if let fileURL = item.source.fileURL {
            do {
                try NSWorkspace.shared.setDesktopImageURL(fileURL, for: screen, options: [:])
                soundService.play(.approve)
                showToast(l10n.t("toast.wallpaperSet"))
            } catch {
                showToast(error.localizedDescription)
            }
            return
        }

        // Archive entry: export clean PNG into Application Support/LoopView/Wallpapers first
        let loader = imageLoader
        let edit = editService
        let source = item.source
        Task {
            guard let cg = await loader.loadCGImage(for: source, maxPixelSize: nil) else {
                showToast(l10n.t("toast.actionFailed"))
                return
            }
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory())
            let dir = appSupport.appendingPathComponent("LoopView/Wallpapers", isDirectory: true)
            let dest = dir.appendingPathComponent("wallpaper_\(Int(Date().timeIntervalSince1970)).png")
            do {
                try edit.saveImage(cg, to: dest, format: .png, quality: 1.0)
                try NSWorkspace.shared.setDesktopImageURL(dest, for: screen, options: [:])
                soundService.play(.approve)
                showToast(l10n.t("toast.wallpaperSet"))
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    public func openItem(_ item: MediaItem, withApplicationAt appURL: URL) {
        guard let fileURL = item.source.fileURL else { return }
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([fileURL], withApplicationAt: appURL, configuration: config)
    }

    public func openRenameSheet(for item: MediaItem? = nil) {
        let target = item ?? inspectedMediaItem ?? activeItem
        guard let target, !target.source.isArchiveEntry else { return }
        renameTargetItem = target
    }

    public enum RenameError: LocalizedError, Sendable {
        case notAFile
        case invalidName
        case alreadyExists(String)

        public var errorDescription: String? {
            switch self {
            case .notAFile: return "Archive entries cannot be renamed in place."
            case .invalidName: return "Invalid filename."
            case .alreadyExists(let name): return "A file named \"\(name)\" already exists."
            }
        }
    }

    @discardableResult
    public func renameItem(_ item: MediaItem, toNewFilename rawName: String) throws -> MediaItem {
        guard let oldURL = item.source.fileURL else {
            throw RenameError.notAFile
        }
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("/"),
              !trimmed.contains(":"),
              trimmed != ".",
              trimmed != ".." else {
            throw RenameError.invalidName
        }

        let oldExt = oldURL.pathExtension
        let finalFilename: String
        if (trimmed as NSString).pathExtension.isEmpty && !oldExt.isEmpty {
            finalFilename = "\(trimmed).\(oldExt)"
        } else {
            finalFilename = trimmed
        }

        let newURL = oldURL.deletingLastPathComponent().appendingPathComponent(finalFilename)
        if newURL.standardizedFileURL == oldURL.standardizedFileURL {
            return item
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: newURL.path) {
            throw RenameError.alreadyExists(finalFilename)
        }

        try fm.moveItem(at: oldURL, to: newURL)

        let newSource = MediaSource.file(newURL)
        let oldMeta = item.review
        if !oldMeta.isEmpty {
            if oldMeta.status != .none {
                _ = reviewStore.setStatus(oldMeta.status, forIDs: [newSource.canonicalKey])
            }
            if oldMeta.rating > 0 {
                _ = reviewStore.setRating(oldMeta.rating, forIDs: [newSource.canonicalKey])
            }
            if oldMeta.colorTag != .none {
                _ = reviewStore.setColorTag(oldMeta.colorTag, forIDs: [newSource.canonicalKey])
            }
        }

        let updated = MediaItem(
            source: newSource,
            name: finalFilename,
            fileSize: item.fileSize,
            modifiedDate: Date(),
            pixelSize: item.pixelSize,
            review: oldMeta
        )

        if let idx = allItems.firstIndex(where: { $0.id == item.id }) {
            allItems[idx] = updated
        }
        if selectedItemIDs.remove(item.id) != nil {
            selectedItemIDs.insert(updated.id)
        }
        if activeItemID == item.id {
            activeItemID = updated.id
        }
        if selectionAnchorID == item.id {
            selectionAnchorID = updated.id
        }
        if compareLeftItem?.id == item.id {
            compareLeftItem = updated
        }
        if compareRightItem?.id == item.id {
            compareRightItem = updated
        }
        applyFilters()
        showToast(l10n.t("toast.renamedFile", finalFilename))
        return updated
    }

    private func insertSavedSiblingFileIfInCurrentFolder(_ url: URL) {
        guard !isArchiveContainer,
              let container = currentContainerURL,
              url.deletingLastPathComponent().standardizedFileURL == container.standardizedFileURL else {
            return
        }
        let source = MediaSource.file(url)
        guard !allItems.contains(where: { $0.id == source.canonicalKey }) else { return }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? Int64) ?? 0
        let mod = attrs?[.modificationDate] as? Date
        let item = MediaItem(
            source: source,
            name: url.lastPathComponent,
            fileSize: size,
            modifiedDate: mod,
            pixelSize: imageLoader.probePixelSize(for: source),
            review: reviewStore.metadata(for: source)
        )
        allItems.append(item)
        applyFilters()
    }

    private func showPreviewReviewFlash(_ flash: PreviewReviewFlash) {
        previewFlashTask?.cancel()
        hudState.previewReviewFlash = flash
        previewFlashTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 950_000_000)
            guard !Task.isCancelled, let self else { return }
            self.hudState.previewReviewFlash = nil
        }
    }

    // MARK: - Settings Forwarding

    public func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        settingsStore.update(mutate)
        settings = settingsStore.settings
    }

    public func setLanguage(_ language: AppLanguage) {
        updateSettings { $0.language = language }
    }

    public func setAppearance(_ appearance: AppAppearance) {
        updateSettings { $0.appearance = appearance }
    }

    public func toggleAlwaysOnTop() {
        updateSettings { $0.alwaysOnTop.toggle() }
    }

    public func toggleGrayscale() {
        isGrayscalePreview.toggle()
    }

    public func toggleColorPicker() {
        isColorPickerActive.toggle()
    }

    public func setPickedColor(_ color: PickedColor?) {
        pickedColor = color
    }

    // MARK: - Session Persistence & Canvas Autosave

    public func restoreLastSessionIfNeeded(skipIfContentLoaded: Bool = true) {
        guard !hasAttemptedSessionRestore else { return }
        hasAttemptedSessionRestore = true
        guard settings.restoreLastSession else { return }
        if skipIfContentLoaded && (currentContainerURL != nil || !board.items.isEmpty) {
            return
        }
        guard let snapshot = sessionStore.loadSession() else { return }

        var restoredSomething = false
        if let path = snapshot.lastContainerPath, FileManager.default.fileExists(atPath: path) {
            let url = URL(fileURLWithPath: path)
            if snapshot.isArchiveContainer && MediaItem.isSupportedArchive(url: url) {
                openArchive(url, selectFilename: snapshot.lastSelectedFilename, switchMode: false)
                restoredSomething = true
            } else {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                    let selectURL = snapshot.lastSelectedFilename.map { url.appendingPathComponent($0) }
                    openFolder(url, selectFileURL: selectURL, switchMode: false)
                    restoredSomething = true
                }
            }
        }

        if snapshot.hasAutosavedCanvas, let autosaved = sessionStore.loadAutosaveBoard(), !autosaved.items.isEmpty {
            boardStore.clearHistory()
            board = autosaved
            canvasZoomPercent = max(Int((autosaved.viewport.zoom * 100.0).rounded()), 1)
            syncUndoRedoFlags()
            restoredSomething = true
        }

        if restoredSomething {
            workspaceMode = snapshot.workspaceMode
            updateSettings { $0.browserSplitRatio = snapshot.browserSplitRatio }
        }
    }

    public func saveWindowFrame(_ frame: CGRect) {
        guard isPrimaryWindow else { return }
        sessionStore.updateWindowFrameAsync(WindowFrameRect(frame), fallbackSnapshot: buildSessionSnapshot())
    }

    public func savedWindowFrame() -> CGRect? {
        sessionStore.loadSession()?.windowFrame?.cgRect
    }

    public func scheduleSessionSave() {
        guard isPrimaryWindow else { return }
        sessionSaveTask?.cancel()
        sessionSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, let self else { return }
            let snapshot = self.buildSessionSnapshot()
            let store = self.sessionStore
            Task.detached(priority: .utility) {
                var merged = snapshot
                merged.windowFrame = store.loadSession()?.windowFrame
                store.saveSession(merged)
            }
        }
    }

    private func buildSessionSnapshot() -> SessionSnapshot {
        SessionSnapshot(
            lastContainerPath: currentContainerURL?.standardizedFileURL.path,
            isArchiveContainer: isArchiveContainer,
            lastSelectedFilename: activeItem?.name,
            workspaceMode: workspaceMode,
            browserSplitRatio: settings.browserSplitRatio,
            windowFrame: nil,
            hasAutosavedCanvas: !board.items.isEmpty,
            savedAt: Date()
        )
    }

    private func scheduleCanvasAutosave() {
        guard isPrimaryWindow else { return }
        canvasAutosaveTask?.cancel()
        let boardSnapshot = board
        let store = sessionStore
        canvasAutosaveTask = Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            await Task.detached(priority: .utility) {
                if boardSnapshot.items.isEmpty {
                    store.clearAutosaveBoard()
                } else {
                    store.saveAutosaveBoard(boardSnapshot)
                }
            }.value
            await MainActor.run { [weak self] in
                self?.scheduleSessionSave()
            }
        }
    }

    // MARK: - Opening Files, Folders, Archives & Boards

    public func openURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }

        if let boardURL = urls.first(where: { MediaItem.isBoardFile(url: $0) }) {
            openBoard(from: boardURL)
            return
        }

        if let archiveURL = urls.first(where: { MediaItem.isSupportedArchive(url: $0) }) {
            openArchive(archiveURL)
            return
        }

        var isDir: ObjCBool = false
        if urls.count == 1,
           FileManager.default.fileExists(atPath: urls[0].path, isDirectory: &isDir),
           isDir.boolValue {
            openFolder(urls[0])
            return
        }

        let imageURLs = urls.filter { MediaItem.isSupportedImage(url: $0) }
        if !imageURLs.isEmpty {
            if workspaceMode == .canvas {
                addURLsToCanvas(imageURLs)
            } else {
                let firstImage = imageURLs[0]
                let parentFolder = firstImage.deletingLastPathComponent()
                openFolder(parentFolder, selectFileURL: firstImage, switchMode: true)
                if settings.openImageFilesInPreviewMode {
                    enterPreviewMode(origin: .finderLaunch)
                }
            }
            return
        }

        for url in urls {
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                openFolder(url)
                return
            }
        }

        showToast(l10n.t("toast.unsupportedFiles"))
    }

    public func openFolder(_ folderURL: URL, selectFileURL: URL? = nil, switchMode: Bool = true) {
        containerLoadTask?.cancel()
        containerLoadToken &+= 1
        let loadToken = containerLoadToken

        let isDifferentContainer = currentContainerURL?.standardizedFileURL != folderURL.standardizedFileURL
        isLoadingFolder = true
        loadingMessage = l10n.t("browser.loading")
        errorMessage = nil
        if switchMode {
            workspaceMode = .browser
        }

        // Fast path when opening a specific image (e.g. Finder double-click):
        // show the target image immediately and scan parent top-level without triggering a large-folder modal.
        if let targetURL = selectFileURL, MediaItem.isSupportedImage(url: targetURL) {
            currentContainerURL = folderURL
            isArchiveContainer = false
            recordRecentContainer(folderURL)

            let source = MediaSource.file(targetURL)
            let probedSeedSize = imageLoader.probePixelSize(for: source)
            let seed = MediaItem(
                source: source,
                fileSize: 0,
                modifiedDate: nil,
                pixelSize: probedSeedSize,
                review: reviewStore.metadata(for: source)
            )
            allItems = [seed]
            filteredItems = [seed]
            selectedItemIDs = [seed.id]
            activeItemID = seed.id
            selectionAnchorID = seed.id
            if isPreviewMode && previewOrigin == .finderLaunch && probedSeedSize != nil {
                previewAspectFitTrigger += 1
            }

            let scanner = folderScanner
            containerLoadTask = Task.detached(priority: .userInitiated) { [weak self] in
                let entries = scanner.scanTopLevelOnly(at: folderURL)
                guard !Task.isCancelled else { return }
                await self?.streamScannedEntriesIntoBrowser(
                    entries,
                    rootURL: folderURL,
                    selectFileURL: targetURL,
                    isDifferentContainer: isDifferentContainer,
                    loadToken: loadToken
                )
            }
            return
        }

        // Recursive scan path with large-folder guard (>500 images or >2 GB)
        let scanner = folderScanner
        containerLoadTask = Task.detached(priority: .userInitiated) { [weak self] in
            let summary = scanner.scanFolder(
                at: folderURL,
                targetMode: .browser,
                selectFileURL: nil,
                switchMode: switchMode
            )
            guard !Task.isCancelled else { return }

            if summary.exceedsThreshold {
                await MainActor.run { [weak self] in
                    guard let self, self.containerLoadToken == loadToken else { return }
                    self.isLoadingFolder = false
                    if !self.isCanvasImporting {
                        self.loadingMessage = nil
                    }
                    self.pendingLargeFolderAlert = summary
                }
                return
            }

            await MainActor.run { [weak self] in
                guard let self, self.containerLoadToken == loadToken else { return }
                self.currentContainerURL = folderURL
                self.isArchiveContainer = false
                self.recordRecentContainer(folderURL)
                if isDifferentContainer {
                    self.allItems = []
                    self.filteredItems = []
                    self.selectedItemIDs = []
                    self.activeItemID = nil
                    self.selectionAnchorID = nil
                }
            }

            await self?.streamScannedEntriesIntoBrowser(
                summary.recursiveEntries,
                rootURL: folderURL,
                selectFileURL: nil,
                isDifferentContainer: isDifferentContainer,
                loadToken: loadToken
            )
        }
    }

    /// Resolves a pending large-folder guard prompt for either Browser or Canvas target.
    public func resolveLargeFolderAlert(_ choice: LargeFolderLoadChoice) {
        guard let summary = pendingLargeFolderAlert else { return }
        pendingLargeFolderAlert = nil

        let chosenEntries: [ScannedImageEntry]
        switch choice {
        case .cancel:
            return
        case .loadAll:
            chosenEntries = summary.recursiveEntries
        case .topLevelOnly:
            chosenEntries = summary.topLevelEntries
        case .loadCapped(let limit):
            chosenEntries = Array(summary.recursiveEntries.prefix(max(limit, 1)))
        }

        switch summary.targetMode {
        case .browser:
            containerLoadTask?.cancel()
            containerLoadToken &+= 1
            let loadToken = containerLoadToken
            let isDifferentContainer = currentContainerURL?.standardizedFileURL != summary.rootURL.standardizedFileURL

            isLoadingFolder = true
            loadingMessage = l10n.t("browser.loading")
            currentContainerURL = summary.rootURL
            isArchiveContainer = false
            if summary.switchMode {
                workspaceMode = .browser
            }
            recordRecentContainer(summary.rootURL)
            if isDifferentContainer {
                allItems = []
                filteredItems = []
                selectedItemIDs = []
                activeItemID = nil
                selectionAnchorID = nil
            }

            containerLoadTask = Task.detached(priority: .userInitiated) { [weak self] in
                await self?.streamScannedEntriesIntoBrowser(
                    chosenEntries,
                    rootURL: summary.rootURL,
                    selectFileURL: summary.selectFileURL,
                    isDifferentContainer: isDifferentContainer,
                    loadToken: loadToken
                )
            }

        case .canvas:
            guard !chosenEntries.isEmpty else { return }
            let mediaItems = chosenEntries.map { entry in
                MediaItem(
                    source: .file(entry.url),
                    fileSize: entry.fileSize,
                    modifiedDate: entry.modifiedDate
                )
            }
            addMediaItemsToCanvas(
                mediaItems,
                at: summary.canvasWorldPoint,
                switchToCanvas: false,
                showFeedback: summary.showFeedback,
                autoFit: summary.autoFitCanvas
            )
        }
    }

    /// Probes and streams scanned entries into Browser: first 60 immediately, then batches of 150 cooperatively.
    private nonisolated func streamScannedEntriesIntoBrowser(
        _ entries: [ScannedImageEntry],
        rootURL: URL,
        selectFileURL: URL?,
        isDifferentContainer: Bool,
        loadToken: UInt64
    ) async {
        let reviewSnapshot = reviewStore
        let loader = imageLoader
        let totalCount = entries.count

        if entries.isEmpty {
            await MainActor.run { [weak self] in
                guard let self, self.containerLoadToken == loadToken else { return }
                self.allItems = []
                self.isLoadingFolder = false
                if !self.isCanvasImporting {
                    self.loadingMessage = nil
                }
                self.applyFilters()
                self.selectedItemIDs = []
                self.activeItemID = nil
                self.selectionAnchorID = nil
                if isDifferentContainer {
                    self.compareLeftItem = nil
                    self.compareRightItem = nil
                }
            }
            return
        }

        let firstBatchSize = 60
        let subsequentBatchSize = 150
        var offset = 0
        var isFirstBatch = true

        while offset < totalCount {
            if Task.isCancelled { return }
            let batchLimit = isFirstBatch ? firstBatchSize : subsequentBatchSize
            let end = min(offset + batchLimit, totalCount)
            var batch: [MediaItem] = []
            batch.reserveCapacity(end - offset)

            for idx in offset..<end {
                if Task.isCancelled { return }
                let entry = entries[idx]
                let source = MediaSource.file(entry.url)
                let review = reviewSnapshot.metadata(for: source)
                let probedSize = loader.probePixelSize(for: source)
                batch.append(
                    MediaItem(
                        source: source,
                        fileSize: entry.fileSize,
                        modifiedDate: entry.modifiedDate,
                        pixelSize: probedSize,
                        review: review
                    )
                )
            }

            if Task.isCancelled { return }
            let committedBatch = batch
            let loadedSoFar = end
            let isDone = end >= totalCount
            let firstBatchFlag = isFirstBatch

            await MainActor.run { [weak self] in
                guard let self, self.containerLoadToken == loadToken else { return }
                if firstBatchFlag {
                    self.allItems = committedBatch
                } else {
                    self.allItems.append(contentsOf: committedBatch)
                }

                if isDone {
                    self.isLoadingFolder = false
                    if !self.isCanvasImporting {
                        self.loadingMessage = nil
                    }
                } else {
                    self.loadingMessage = self.l10n.t("browser.streamingProgress", loadedSoFar, totalCount)
                }

                self.applyFilters()

                if firstBatchFlag || (isDone && selectFileURL != nil) {
                    if let targetURL = selectFileURL {
                        let targetKey = MediaSource.file(targetURL).canonicalKey
                        if self.filteredItems.contains(where: { $0.id == targetKey }) {
                            self.selectedItemIDs = [targetKey]
                            self.activeItemID = targetKey
                            self.selectionAnchorID = targetKey
                            if self.isPreviewMode && self.previewOrigin == .finderLaunch {
                                self.previewAspectFitTrigger += 1
                            }
                        } else if self.activeItemID == nil, let first = self.filteredItems.first {
                            self.selectedItemIDs = [first.id]
                            self.activeItemID = first.id
                            self.selectionAnchorID = first.id
                        }
                    } else if self.activeItemID == nil, let first = self.filteredItems.first {
                        self.selectedItemIDs = [first.id]
                        self.activeItemID = first.id
                        self.selectionAnchorID = first.id
                    }

                    if firstBatchFlag && (isDifferentContainer || self.compareLeftItem == nil) {
                        self.compareLeftItem = self.filteredItems.first
                        self.compareRightItem = self.filteredItems.count >= 2 ? self.filteredItems[1] : nil
                    }
                }
            }

            offset = end
            isFirstBatch = false
        }
    }

    public func openArchive(_ archiveURL: URL, selectFilename: String? = nil, switchMode: Bool = true) {
        containerLoadTask?.cancel()
        containerLoadToken &+= 1
        let loadToken = containerLoadToken

        let isDifferentContainer = currentContainerURL?.standardizedFileURL != archiveURL.standardizedFileURL
        isLoadingFolder = true
        loadingMessage = l10n.t("browser.loading")
        currentContainerURL = archiveURL
        isArchiveContainer = true
        errorMessage = nil
        recordRecentContainer(archiveURL)
        if isDifferentContainer {
            allItems = []
            filteredItems = []
            selectedItemIDs = []
            activeItemID = nil
            selectionAnchorID = nil
        }

        let archive = archiveService
        let reviewSnapshot = reviewStore
        containerLoadTask = Task.detached(priority: .userInitiated) {
            do {
                let entries = try archive.listImageEntries(in: archiveURL)
                if Task.isCancelled { return }
                let items: [MediaItem] = entries.map { entry in
                    let source = MediaSource.archiveEntry(archiveURL: archiveURL, entryPath: entry.path)
                    let review = reviewSnapshot.metadata(for: source)
                    return MediaItem(
                        source: source,
                        name: entry.name,
                        fileSize: Int64(entry.uncompressedSize),
                        modifiedDate: entry.modifiedDate,
                        review: review
                    )
                }

                if Task.isCancelled { return }
                await MainActor.run { [weak self] in
                    guard let self, self.containerLoadToken == loadToken else { return }
                    self.allItems = items
                    self.isLoadingFolder = false
                    if !self.isCanvasImporting {
                        self.loadingMessage = nil
                    }
                    if switchMode {
                        self.workspaceMode = .browser
                    }
                    self.applyFilters()
                    if let targetName = selectFilename,
                       let match = self.filteredItems.first(where: { $0.name == targetName }) {
                        self.selectedItemIDs = [match.id]
                        self.activeItemID = match.id
                        self.selectionAnchorID = match.id
                    } else if let first = self.filteredItems.first {
                        self.selectedItemIDs = [first.id]
                        self.activeItemID = first.id
                        self.selectionAnchorID = first.id
                    } else {
                        self.selectedItemIDs = []
                        self.activeItemID = nil
                        self.selectionAnchorID = nil
                    }

                    if isDifferentContainer || self.compareLeftItem == nil {
                        self.compareLeftItem = self.filteredItems.first
                        self.compareRightItem = self.filteredItems.count >= 2 ? self.filteredItems[1] : nil
                    }
                }
            } catch {
                if Task.isCancelled { return }
                await MainActor.run { [weak self] in
                    guard let self, self.containerLoadToken == loadToken else { return }
                    self.isLoadingFolder = false
                    if !self.isCanvasImporting {
                        self.loadingMessage = nil
                    }
                    self.errorMessage = error.localizedDescription
                    self.showToast(self.l10n.t("toast.errorGeneric", error.localizedDescription))
                }
            }
        }
    }

    public func openBoard(from url: URL) {
        do {
            let loaded = try boardStore.load(from: url)
            boardStore.clearHistory()
            board = loaded
            currentBoardURL = url
            selectedCanvasItemIDs = []
            canvasQuickPeekItemID = nil
            canvasZoomPercent = Int((loaded.viewport.zoom * 100.0).rounded())
            syncUndoRedoFlags()
            workspaceMode = .canvas
            recordRecentBoard(url)
            scheduleCanvasAutosave()
            showToast(l10n.t("toast.boardLoaded"))
        } catch {
            errorMessage = error.localizedDescription
            showToast(l10n.t("toast.errorGeneric", error.localizedDescription))
        }
    }

    public func saveBoard(to url: URL? = nil, embedImages: Bool = false) {
        guard let targetURL = url ?? currentBoardURL else {
            promptSaveBoard()
            return
        }
        var doc = board
        doc.name = targetURL.deletingPathExtension().lastPathComponent
        let store = boardStore
        let docSnapshot = doc
        Task.detached(priority: .userInitiated) {
            do {
                try store.save(board: docSnapshot, to: targetURL, embedImages: embedImages)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.board.name = docSnapshot.name
                    self.currentBoardURL = targetURL
                    self.recordRecentBoard(targetURL)
                    self.showToast(self.l10n.t("toast.boardSaved"))
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.errorMessage = error.localizedDescription
                    self.showToast(self.l10n.t("toast.errorGeneric", error.localizedDescription))
                }
            }
        }
    }

    public func newEmptyBoard() {
        boardStore.clearHistory()
        board = CanvasBoardDocument()
        currentBoardURL = nil
        selectedCanvasItemIDs = []
        canvasQuickPeekItemID = nil
        canvasZoomPercent = 100
        syncUndoRedoFlags()
        workspaceMode = .canvas
        scheduleCanvasAutosave()
    }

    private func recordRecentBoard(_ url: URL) {
        let path = url.standardizedFileURL.path
        updateSettings { s in
            s.recentBoardPaths.removeAll { $0 == path }
            s.recentBoardPaths.insert(path, at: 0)
            if s.recentBoardPaths.count > 10 {
                s.recentBoardPaths = Array(s.recentBoardPaths.prefix(10))
            }
        }
    }

    private func recordRecentContainer(_ url: URL) {
        let path = url.standardizedFileURL.path
        updateSettings { s in
            s.recentContainerPaths.removeAll { $0 == path }
            s.recentContainerPaths.insert(path, at: 0)
            if s.recentContainerPaths.count > 8 {
                s.recentContainerPaths = Array(s.recentContainerPaths.prefix(8))
            }
        }
    }

    public func removeRecentContainer(_ path: String) {
        updateSettings { s in
            s.recentContainerPaths.removeAll { $0 == path }
        }
    }

    public func clearRecentContainers() {
        updateSettings { s in
            s.recentContainerPaths.removeAll()
        }
    }

    // MARK: - Native Open / Save Panels

    public func promptOpenFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = l10n.t("toolbar.openFolder")
        if panel.runModal() == .OK, let url = panel.url {
            if workspaceMode == .canvas {
                addURLsToCanvas([url], autoFitIfEmptyOrRequested: true, showFeedback: true)
            } else {
                openFolder(url, switchMode: true)
            }
        }
    }

    public func promptAddFolderToCanvas() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = l10n.t("canvas.toolbar.addFolder")
        if panel.runModal() == .OK, let url = panel.url {
            addURLsToCanvas([url], autoFitIfEmptyOrRequested: true, showFeedback: true)
        }
    }

    public func promptOpenArchive() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.zip]
        if let cbz = UTType(filenameExtension: "cbz") {
            types.append(cbz)
        }
        panel.allowedContentTypes = types
        panel.prompt = l10n.t("toolbar.openArchive")
        if panel.runModal() == .OK, let url = panel.url {
            openArchive(url)
        }
    }

    public func promptOpenBoard() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if let looopType = UTType(filenameExtension: MediaItem.boardFileExtension) {
            panel.allowedContentTypes = [looopType, .json]
        }
        panel.prompt = l10n.t("canvas.toolbar.openBoard")
        if panel.runModal() == .OK, let url = panel.url {
            openBoard(from: url)
        }
    }

    public func promptSaveBoard(embedImages: Bool = false) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(board.name).\(MediaItem.boardFileExtension)"
        if let looopType = UTType(filenameExtension: MediaItem.boardFileExtension) {
            panel.allowedContentTypes = [looopType]
        }
        panel.prompt = l10n.t("canvas.toolbar.saveBoard")
        if panel.runModal() == .OK, let url = panel.url {
            saveBoard(to: url, embedImages: embedImages)
        }
    }

    public func promptAddImagesToCanvas() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.prompt = l10n.t("canvas.toolbar.addImages")
        if panel.runModal() == .OK {
            addURLsToCanvas(panel.urls)
        }
    }

    public func promptAddFavoriteFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = l10n.t("browser.favorites.add")
        if panel.runModal() == .OK, let url = panel.url {
            addFavoriteFolder(url)
        }
    }

    public func promptMoveAllApproved() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = l10n.t("browser.favorites.add")
        if panel.runModal() == .OK, let url = panel.url {
            moveAllApproved(to: url)
        }
    }

    // MARK: - Browser Selection, Filtering & Sorting

    public func resetFilters() {
        filterStatus = .all
        filterMinRating = 0
        filterColor = .all
        searchQuery = ""
    }

    public func applyFilters() {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        var result = allItems.filter { item in
            switch filterStatus {
            case .all: break
            case .approved: if item.review.status != .approved { return false }
            case .maybe: if item.review.status != .maybe { return false }
            case .rejected: if item.review.status != .rejected { return false }
            case .unreviewed: if item.review.status != .none { return false }
            }

            if filterMinRating > 0 && item.review.rating < filterMinRating {
                return false
            }

            switch filterColor {
            case .all:
                break
            case .none:
                if item.review.colorTag != .none { return false }
            default:
                if let targetTag = filterColor.colorTag, item.review.colorTag != targetTag {
                    return false
                }
            }

            if !query.isEmpty && !item.name.lowercased().contains(query) {
                return false
            }

            return true
        }

        switch sortOrder {
        case .nameAsc:
            result.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .nameDesc:
            result.sort { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
        case .dateDesc:
            result.sort { ($0.modifiedDate ?? .distantPast) > ($1.modifiedDate ?? .distantPast) }
        case .dateAsc:
            result.sort { ($0.modifiedDate ?? .distantPast) < ($1.modifiedDate ?? .distantPast) }
        case .sizeDesc:
            result.sort { $0.fileSize > $1.fileSize }
        case .ratingDesc:
            result.sort {
                if $0.review.rating != $1.review.rating {
                    return $0.review.rating > $1.review.rating
                }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }

        filteredItems = result

        if let activeID = activeItemID, !result.contains(where: { $0.id == activeID }) {
            activeItemID = result.first?.id
        }

        // Prune hidden selections so batch actions never affect filtered-out items
        let visibleIDs = Set(result.map(\.id))
        var prunedSelection = selectedItemIDs.intersection(visibleIDs)
        if prunedSelection.isEmpty, let activeID = activeItemID, visibleIDs.contains(activeID) {
            prunedSelection = [activeID]
        }
        selectedItemIDs = prunedSelection
        if let anchor = selectionAnchorID, !visibleIDs.contains(anchor) {
            selectionAnchorID = activeItemID
        }
    }

    public func selectItem(_ item: MediaItem, mode: BrowserSelectionMode) {
        switch mode {
        case .replace:
            selectedItemIDs = [item.id]
            activeItemID = item.id
            selectionAnchorID = item.id
        case .toggle:
            if selectedItemIDs.contains(item.id) {
                if selectedItemIDs.count > 1 {
                    selectedItemIDs.remove(item.id)
                    if activeItemID == item.id {
                        activeItemID = filteredItems.first(where: { selectedItemIDs.contains($0.id) })?.id
                    }
                }
            } else {
                selectedItemIDs.insert(item.id)
                activeItemID = item.id
            }
            selectionAnchorID = item.id
        case .range:
            let anchorID = selectionAnchorID ?? activeItemID ?? item.id
            guard let targetIdx = filteredItems.firstIndex(where: { $0.id == item.id }),
                  let anchorIdx = filteredItems.firstIndex(where: { $0.id == anchorID }) else {
                selectItem(item, mode: .replace)
                return
            }
            let lower = min(anchorIdx, targetIdx)
            let upper = max(anchorIdx, targetIdx)
            selectedItemIDs = Set(filteredItems[lower...upper].map(\.id))
            activeItemID = item.id
            if selectionAnchorID == nil {
                selectionAnchorID = anchorID
            }
        }
    }

    public func selectItem(_ item: MediaItem, extending: Bool = false) {
        selectItem(item, mode: extending ? .toggle : .replace)
    }

    public func setSelection(_ ids: Set<String>, activeID: String? = nil) {
        let visibleIDs = Set(filteredItems.map(\.id))
        let validIDs = ids.intersection(visibleIDs)
        selectedItemIDs = validIDs
        if let explicit = activeID, validIDs.contains(explicit) {
            activeItemID = explicit
            selectionAnchorID = explicit
        } else if let firstSelected = filteredItems.first(where: { validIDs.contains($0.id) }) {
            activeItemID = firstSelected.id
            selectionAnchorID = firstSelected.id
        }
    }

    public func selectNextItem() {
        guard !filteredItems.isEmpty else { return }
        guard let currentID = activeItemID,
              let idx = filteredItems.firstIndex(where: { $0.id == currentID }) else {
            selectItem(filteredItems[0])
            return
        }
        let nextIdx = min(idx + 1, filteredItems.count - 1)
        selectItem(filteredItems[nextIdx])
    }

    public func selectPreviousItem() {
        guard !filteredItems.isEmpty else { return }
        guard let currentID = activeItemID,
              let idx = filteredItems.firstIndex(where: { $0.id == currentID }) else {
            selectItem(filteredItems[0])
            return
        }
        let prevIdx = max(idx - 1, 0)
        selectItem(filteredItems[prevIdx])
    }

    public func selectAllFiltered() {
        selectedItemIDs = Set(filteredItems.map(\.id))
        if activeItemID == nil {
            activeItemID = filteredItems.first?.id
        }
    }

    public func clearSelection() {
        selectedItemIDs.removeAll()
    }

    // MARK: - Review & File Operations (with Auto-Advance & Batch Actions)

    private func targetItemIDs(from ids: Set<String>?) -> Set<String> {
        if let ids, !ids.isEmpty { return ids }
        if workspaceMode == .canvas {
            let canvasKeys = selectedCanvasItems.map(\.source.canonicalKey)
            if !canvasKeys.isEmpty { return Set(canvasKeys) }
        }
        if !selectedItemIDs.isEmpty { return selectedItemIDs }
        if let active = activeItemID { return [active] }
        return []
    }

    public func setReviewStatus(_ status: ReviewStatus, for ids: Set<String>? = nil) {
        let targets = targetItemIDs(from: ids)
        guard !targets.isEmpty else { return }
        let shouldAdvance = settings.autoAdvanceOnReview && (workspaceMode == .browser || isPreviewMode) && targets.count == 1 && ids == nil
        let previousIndex = activeItemID.flatMap { id in filteredItems.firstIndex(where: { $0.id == id }) }

        let updatedMap = reviewStore.setStatus(status, forIDs: targets)
        for i in allItems.indices {
            if let updated = updatedMap[allItems[i].id] {
                allItems[i].review = updated
            }
        }
        applyFilters()
        objectWillChange.send()

        switch status {
        case .approved: soundService.play(.approve)
        case .maybe: soundService.play(.maybe)
        case .rejected: soundService.play(.reject)
        case .none: break
        }

        if isPreviewMode {
            let accentHex: String
            switch status {
            case .approved: accentHex = "#30D158"
            case .maybe: accentHex = "#FF9F0A"
            case .rejected: accentHex = "#FF453A"
            case .none: accentHex = "#8E8E93"
            }
            showPreviewReviewFlash(
                PreviewReviewFlash(
                    symbolName: status.sfSymbolName,
                    labelKey: status.localizationKey,
                    accentHex: accentHex
                )
            )
        }

        if shouldAdvance {
            advanceAfterReview(previousIndex: previousIndex, previousID: targets.first)
        }
    }

    public func setRating(_ rating: Int, for ids: Set<String>? = nil) {
        let targets = targetItemIDs(from: ids)
        guard !targets.isEmpty else { return }
        let shouldAdvance = settings.autoAdvanceOnReview && (workspaceMode == .browser || isPreviewMode) && targets.count == 1 && ids == nil
        let previousIndex = activeItemID.flatMap { id in filteredItems.firstIndex(where: { $0.id == id }) }

        let clampedRating = min(max(rating, 0), 5)
        let updatedMap = reviewStore.setRating(clampedRating, forIDs: targets)
        for i in allItems.indices {
            if let updated = updatedMap[allItems[i].id] {
                allItems[i].review = updated
            }
        }
        applyFilters()
        objectWillChange.send()

        if isPreviewMode {
            showPreviewReviewFlash(
                PreviewReviewFlash(
                    symbolName: clampedRating > 0 ? "star.fill" : "star.slash",
                    labelKey: "menu.review.rate",
                    accentHex: clampedRating > 0 ? "#FFD60A" : "#8E8E93",
                    starCount: clampedRating
                )
            )
        }

        if shouldAdvance {
            advanceAfterReview(previousIndex: previousIndex, previousID: targets.first)
        }
    }

    private func advanceAfterReview(previousIndex: Int?, previousID: String?) {
        guard !filteredItems.isEmpty else { return }
        if let prevID = previousID,
           let currentIdx = filteredItems.firstIndex(where: { $0.id == prevID }) {
            let nextIdx = min(currentIdx + 1, filteredItems.count - 1)
            selectItem(filteredItems[nextIdx])
        } else if let prevIdx = previousIndex {
            // Item dropped out of current filter — land on the item that slid into its slot
            let nextIdx = min(prevIdx, filteredItems.count - 1)
            selectItem(filteredItems[nextIdx])
        }
    }

    public func setColorTag(_ tag: ColorTag, for ids: Set<String>? = nil) {
        let targets = targetItemIDs(from: ids)
        guard !targets.isEmpty else { return }
        let updatedMap = reviewStore.setColorTag(tag, forIDs: targets)
        for i in allItems.indices {
            if let updated = updatedMap[allItems[i].id] {
                allItems[i].review = updated
            }
        }
        applyFilters()
        objectWillChange.send()
    }

    public func recycleSelectedToTrash() {
        let items = selectedItems
        guard !items.isEmpty else { return }
        recycleItemsToTrash(items)
    }

    /// Moves all items marked `.rejected` in the current folder to macOS Trash with Undo support.
    public func trashAllRejected() {
        let rejected = allItems.filter { $0.review.status == .rejected }
        guard !rejected.isEmpty else { return }
        recycleItemsToTrash(rejected)
    }

    private func recycleItemsToTrash(_ items: [MediaItem]) {
        let fileURLs = items.compactMap { $0.source.fileURL }
        if fileURLs.isEmpty {
            showToast(l10n.t("toast.archiveReadOnly"))
            return
        }

        let removedIDs = Set(items.filter { $0.source.fileURL != nil }.map(\.id))
        Task { [weak self] in
            guard let self else { return }
            do {
                let record = try await self.reviewStore.recycleToTrash(urls: fileURLs)
                guard !record.pairs.isEmpty else { return }
                let oldIndex = self.filteredItems.firstIndex(where: { $0.id == self.activeItemID }) ?? 0
                self.allItems.removeAll { removedIDs.contains($0.id) }
                self.selectedItemIDs.subtract(removedIDs)
                self.applyFilters()
                if !self.filteredItems.isEmpty {
                    let nextIdx = min(oldIndex, self.filteredItems.count - 1)
                    let next = self.filteredItems[nextIdx]
                    self.selectedItemIDs = [next.id]
                    self.activeItemID = next.id
                } else {
                    self.activeItemID = nil
                }
                self.soundService.play(.trash)
                self.showToast(
                    self.l10n.t("toast.movedToTrash", record.pairs.count),
                    canUndo: true,
                    undoLabel: self.l10n.t("common.undo"),
                    undoAction: { [weak self] in self?.undoLastFileOperation() }
                )
            } catch {
                self.showToast(self.l10n.t("toast.errorGeneric", error.localizedDescription))
            }
        }
    }

    /// Moves all items marked `.approved` in the current folder to `folderURL` with Undo support.
    public func moveAllApproved(to folderURL: URL) {
        let approved = allItems.filter { $0.review.status == .approved }
        guard !approved.isEmpty else { return }
        moveItems(approved, to: folderURL, folderName: folderURL.lastPathComponent)
    }

    public func moveSelected(to folder: FavoriteFolder) {
        let items = selectedItems
        guard !items.isEmpty else { return }
        moveItems(items, to: folder.url, folderName: folder.name)
    }

    private func moveItems(_ items: [MediaItem], to folderURL: URL, folderName: String) {
        let fileURLs = items.compactMap { $0.source.fileURL }
        if fileURLs.isEmpty {
            showToast(l10n.t("toast.archiveReadOnly"))
            return
        }
        let movedIDs = Set(items.filter { $0.source.fileURL != nil }.map(\.id))
        do {
            let record = try reviewStore.moveFiles(urls: fileURLs, to: folderURL)
            allItems.removeAll { movedIDs.contains($0.id) }
            selectedItemIDs.subtract(movedIDs)
            applyFilters()
            if let first = filteredItems.first, activeItemID == nil {
                activeItemID = first.id
                selectedItemIDs = [first.id]
            }
            showToast(
                l10n.t("toast.movedToFolder", record.pairs.count, folderName),
                canUndo: true,
                undoLabel: l10n.t("common.undo"),
                undoAction: { [weak self] in self?.undoLastFileOperation() }
            )
        } catch {
            showToast(l10n.t("toast.errorGeneric", error.localizedDescription))
        }
    }

    public func copySelected(to folder: FavoriteFolder) {
        let items = selectedItems
        guard !items.isEmpty else { return }
        let fileURLs = items.compactMap { $0.source.fileURL }
        if fileURLs.isEmpty {
            showToast(l10n.t("toast.archiveReadOnly"))
            return
        }
        do {
            let record = try reviewStore.copyFiles(urls: fileURLs, to: folder.url)
            showToast(
                l10n.t("toast.copiedToFolder", record.pairs.count, folder.name),
                canUndo: true,
                undoLabel: l10n.t("common.undo"),
                undoAction: { [weak self] in self?.undoLastFileOperation() }
            )
        } catch {
            showToast(l10n.t("toast.errorGeneric", error.localizedDescription))
        }
    }

    public func undoLastFileOperation() {
        do {
            guard try reviewStore.undoLastFileOperation() != nil else { return }
            soundService.play(.undo)
            if let folder = currentContainerURL, !isArchiveContainer {
                openFolder(folder)
            }
            showToast(l10n.t("toast.undone"))
        } catch {
            showToast(l10n.t("toast.errorGeneric", error.localizedDescription))
        }
    }

    public func revealInFinder(_ item: MediaItem) {
        reviewStore.revealInFinder(source: item.source)
    }

    public func revealSourceInFinder(_ source: MediaSource) {
        reviewStore.revealInFinder(source: source)
    }

    public func addFavoriteFolder(_ url: URL) {
        let standardized = url.standardizedFileURL.path
        guard !settings.favoriteFolders.contains(where: { $0.path == standardized }) else { return }
        updateSettings { s in
            s.favoriteFolders.append(FavoriteFolder(path: standardized))
        }
    }

    public func removeFavoriteFolder(_ folder: FavoriteFolder) {
        updateSettings { s in
            s.favoriteFolders.removeAll { $0.id == folder.id }
        }
    }

    // MARK: - Canvas Board Operations (Never Touches Disk!)

    public func sendSelectedToCanvas() {
        let items = selectedItems
        guard !items.isEmpty else { return }
        if isPreviewMode {
            isPreviewMode = false
            previewOrigin = .browserGrid
            showPreviewFilmstrip = false
            showPreviewInfoHUD = false
        }
        addMediaItemsToCanvas(items, switchToCanvas: true, showFeedback: true, autoFit: true)
    }

    public func addURLsToCanvas(
        _ urls: [URL],
        at worldPoint: CGPoint? = nil,
        autoFitIfEmptyOrRequested: Bool = false,
        showFeedback: Bool = false
    ) {
        guard !urls.isEmpty else { return }
        if let boardURL = urls.first(where: { MediaItem.isBoardFile(url: $0) }) {
            openBoard(from: boardURL)
            return
        }

        let archive = archiveService
        let loader = imageLoader
        let scanner = folderScanner
        let wasEmpty = board.items.isEmpty
        isCanvasImporting = true
        loadingMessage = l10n.t("canvas.importing")

        Task.detached(priority: .userInitiated) {
            var collected: [MediaItem] = []
            let fm = FileManager.default
            let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]

            // Check if a single folder was dropped/selected -> scan recursively with canvas large-folder guard
            if urls.count == 1 {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: urls[0].path, isDirectory: &isDir), isDir.boolValue {
                    let summary = scanner.scanFolder(
                        at: urls[0],
                        targetMode: .canvas,
                        canvasWorldPoint: worldPoint,
                        autoFitCanvas: autoFitIfEmptyOrRequested || wasEmpty,
                        showFeedback: showFeedback
                    )
                    if summary.exceedsThreshold {
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            self.isCanvasImporting = false
                            if !self.isLoadingFolder {
                                self.loadingMessage = nil
                            }
                            self.pendingLargeFolderAlert = summary
                        }
                        return
                    }
                    collected = summary.recursiveEntries.map { entry in
                        let source = MediaSource.file(entry.url)
                        let probed = loader.probePixelSize(for: source)
                        return MediaItem(
                            source: source,
                            fileSize: entry.fileSize,
                            modifiedDate: entry.modifiedDate,
                            pixelSize: probed
                        )
                    }
                }
            }

            if collected.isEmpty {
                for url in urls {
                    if MediaItem.isSupportedArchive(url: url) {
                        if let entries = try? archive.listImageEntries(in: url) {
                            for entry in entries {
                                let source = MediaSource.archiveEntry(archiveURL: url, entryPath: entry.path)
                                collected.append(MediaItem(source: source, name: entry.name, fileSize: Int64(entry.uncompressedSize)))
                            }
                        }
                        continue
                    }
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                        let summary = scanner.scanFolder(
                            at: url,
                            targetMode: .canvas,
                            canvasWorldPoint: worldPoint,
                            autoFitCanvas: autoFitIfEmptyOrRequested || wasEmpty,
                            showFeedback: showFeedback
                        )
                        if summary.exceedsThreshold {
                            await MainActor.run { [weak self] in
                                guard let self else { return }
                                self.isCanvasImporting = false
                                if !self.isLoadingFolder {
                                    self.loadingMessage = nil
                                }
                                self.pendingLargeFolderAlert = summary
                            }
                            return
                        }
                        for entry in summary.recursiveEntries {
                            let source = MediaSource.file(entry.url)
                            let probed = loader.probePixelSize(for: source)
                            collected.append(
                                MediaItem(
                                    source: source,
                                    fileSize: entry.fileSize,
                                    modifiedDate: entry.modifiedDate,
                                    pixelSize: probed
                                )
                            )
                        }
                    } else if MediaItem.isSupportedImage(url: url) {
                        let vals = try? url.resourceValues(forKeys: keys)
                        let source = MediaSource.file(url)
                        let probed = loader.probePixelSize(for: source)
                        collected.append(
                            MediaItem(
                                source: source,
                                fileSize: Int64(vals?.fileSize ?? 0),
                                modifiedDate: vals?.contentModificationDate,
                                pixelSize: probed
                            )
                        )
                    }
                }
            }

            let finalCollected = collected
            await MainActor.run { [weak self] in
                guard let self else { return }
                if finalCollected.isEmpty {
                    self.isCanvasImporting = false
                    if !self.isLoadingFolder {
                        self.loadingMessage = nil
                    }
                    self.showToast(self.l10n.t("toast.unsupportedFiles"))
                    return
                }
                let shouldFit = autoFitIfEmptyOrRequested || wasEmpty || self.board.items.isEmpty
                self.addMediaItemsToCanvas(
                    finalCollected,
                    at: worldPoint,
                    switchToCanvas: false,
                    showFeedback: showFeedback,
                    autoFit: shouldFit
                )
            }
        }
    }

    public func addMediaItemsToCanvas(
        _ items: [MediaItem],
        at worldPoint: CGPoint? = nil,
        switchToCanvas: Bool = false,
        showFeedback: Bool = false,
        autoFit: Bool = false
    ) {
        guard !items.isEmpty else { return }

        // 300ms rapid-click deduplication guard to prevent accidental duplicate batches
        let batchKeys = items.map(\.source.canonicalKey)
        let now = CFAbsoluteTimeGetCurrent()
        if let prev = lastCanvasAddSignature, prev.keys == batchKeys, (now - prev.timestamp) < 0.30 {
            if switchToCanvas {
                workspaceMode = .canvas
            }
            return
        }
        lastCanvasAddSignature = (batchKeys, now)

        soundService.play(.canvasAdd)
        if switchToCanvas {
            workspaceMode = .canvas
        }
        if showFeedback {
            showToast(l10n.t("toast.sentToCanvas", items.count))
        }

        isCanvasImporting = true
        loadingMessage = l10n.t("canvas.importingCount", items.count)
        let loader = imageLoader
        let inputItems = items

        Task.detached(priority: .userInitiated) {
            var resolvedItems: [(MediaItem, CGSize, Int64)] = []
            resolvedItems.reserveCapacity(inputItems.count)

            for item in inputItems {
                var resolvedFileSize = item.fileSize
                if resolvedFileSize == 0, let url = item.source.fileURL,
                   let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                   let sz = (attrs[.size] as? NSNumber)?.int64Value {
                    resolvedFileSize = sz
                }

                if let known = item.pixelSize, known.width > 0, known.height > 0 {
                    resolvedItems.append((item, known, resolvedFileSize))
                } else if let probed = loader.probePixelSize(for: item.source),
                          probed.width > 0, probed.height > 0 {
                    resolvedItems.append((item, probed, resolvedFileSize))
                } else if let meta = await loader.extractMetadata(for: item.source),
                          meta.pixelWidth > 0, meta.pixelHeight > 0 {
                    resolvedItems.append((item, CGSize(width: meta.pixelWidth, height: meta.pixelHeight), max(resolvedFileSize, meta.fileSize)))
                } else {
                    resolvedItems.append((item, CGSize(width: 800, height: 600), resolvedFileSize))
                }
            }

            let finalResolved = resolvedItems
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.commitCanvasMutation { doc in
                    let maxZ = doc.items.map(\.zIndex).max() ?? 0
                    let basePoint: CGPoint
                    if let wp = worldPoint {
                        basePoint = wp
                    } else if let bounds = doc.boundingRect {
                        basePoint = CGPoint(x: bounds.maxX + 40, y: bounds.minY)
                    } else {
                        basePoint = CGPoint(x: 40, y: 40)
                    }

                    let targetDisplayHeight: Double = 360.0
                    var cursorX = Double(basePoint.x)
                    var cursorY = Double(basePoint.y)
                    let maxRowWidth: Double = 1800.0
                    let rowStartX = cursorX
                    var rowMaxH: Double = 0
                    var addedIDs: Set<UUID> = []

                    for (offset, entry) in finalResolved.enumerated() {
                        let (media, natSize, fileSize) = entry
                        let aspect = Double(natSize.width) / max(Double(natSize.height), 1.0)
                        let displayH = targetDisplayHeight
                        let displayW = max(min(displayH * aspect, 720.0), 120.0)
                        let adjustedH = displayW / max(aspect, 0.05)

                        if offset > 0 && (cursorX - rowStartX + displayW) > maxRowWidth {
                            cursorX = rowStartX
                            cursorY += rowMaxH + 28
                            rowMaxH = 0
                        }

                        let canvasItem = CanvasItem(
                            source: media.source,
                            displayName: media.name,
                            x: cursorX,
                            y: cursorY,
                            width: displayW,
                            height: adjustedH,
                            naturalWidth: Double(natSize.width),
                            naturalHeight: Double(natSize.height),
                            fileSize: fileSize,
                            zIndex: maxZ + offset + 1
                        )
                        doc.items.append(canvasItem)
                        addedIDs.insert(canvasItem.id)

                        cursorX += displayW + 24
                        rowMaxH = max(rowMaxH, adjustedH)
                    }

                    self.selectedCanvasItemIDs = addedIDs
                }

                self.isCanvasImporting = false
                if !self.isLoadingFolder {
                    self.loadingMessage = nil
                }

                if autoFit {
                    self.triggerCanvasFitScene()
                }
            }
        }
    }

    /// Undoably clears all items from the canvas board (never touches files on disk).
    public func clearCanvas() {
        let count = board.items.count
        guard count > 0 else { return }
        commitCanvasMutation { doc in
            doc.items.removeAll()
        }
        selectedCanvasItemIDs.removeAll()
        canvasQuickPeekItemID = nil
        soundService.play(.canvasClear)
        showToast(
            l10n.t("canvas.cleared", count),
            canUndo: true,
            undoLabel: l10n.t("common.undo"),
            undoAction: { [weak self] in self?.undoCanvas() }
        )
    }

    public func commitCanvasMutation(recordUndo: Bool = true, _ mutate: (inout CanvasBoardDocument) -> Void) {
        if recordUndo {
            boardStore.recordSnapshot(board)
        }
        var updated = board
        mutate(&updated)
        updated.updatedAt = Date()
        board = updated
        syncUndoRedoFlags()
        scheduleCanvasAutosave()
    }

    public func updateCanvasViewport(_ viewport: CanvasViewportState) {
        board.viewport = viewport
        canvasZoomPercent = max(Int((viewport.zoom * 100.0).rounded()), 1)
    }

    /// Removes selected items from the canvas board ONLY (with Undo toast). Never modifies or deletes files on disk.
    public func removeSelectedCanvasItems() {
        removeCanvasItems(ids: selectedCanvasItemIDs)
    }

    /// Removes specific item IDs from the canvas board ONLY (used by two-finger double-tap remove & Delete key).
    public func removeCanvasItems(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let removedCount = board.items.filter { ids.contains($0.id) }.count
        guard removedCount > 0 else { return }

        commitCanvasMutation { doc in
            doc.items.removeAll { ids.contains($0.id) }
        }
        selectedCanvasItemIDs.subtract(ids)
        if let peekID = canvasQuickPeekItemID, ids.contains(peekID) {
            canvasQuickPeekItemID = nil
        }

        soundService.play(.canvasRemove)
        showToast(
            l10n.t("canvas.removedFromCanvas", removedCount),
            canUndo: true,
            undoLabel: l10n.t("common.undo"),
            undoAction: { [weak self] in self?.undoCanvas() }
        )
    }

    public func toggleCanvasQuickPeek() {
        if canvasQuickPeekItemID != nil {
            canvasQuickPeekItemID = nil
            return
        }
        if let topSelected = board.items
            .filter({ selectedCanvasItemIDs.contains($0.id) })
            .max(by: { $0.zIndex < $1.zIndex }) {
            canvasQuickPeekItemID = topSelected.id
        } else if let topAny = board.items.max(by: { $0.zIndex < $1.zIndex }) {
            canvasQuickPeekItemID = topAny.id
        }
    }

    public func dismissCanvasQuickPeek() {
        canvasQuickPeekItemID = nil
    }

    public func undoCanvas() {
        if let previous = boardStore.undo(current: board) {
            board = previous
            let validIDs = Set(previous.items.map(\.id))
            selectedCanvasItemIDs = selectedCanvasItemIDs.intersection(validIDs)
            if let peekID = canvasQuickPeekItemID, !validIDs.contains(peekID) {
                canvasQuickPeekItemID = nil
            }
            syncUndoRedoFlags()
            scheduleCanvasAutosave()
            soundService.play(.undo)
        }
    }

    public func redoCanvas() {
        if let next = boardStore.redo(current: board) {
            board = next
            let validIDs = Set(next.items.map(\.id))
            selectedCanvasItemIDs = selectedCanvasItemIDs.intersection(validIDs)
            syncUndoRedoFlags()
            scheduleCanvasAutosave()
        }
    }

    private func syncUndoRedoFlags() {
        canUndoCanvas = boardStore.canUndo
        canRedoCanvas = boardStore.canRedo
    }

    private func targetCanvasIndices(in doc: CanvasBoardDocument) -> [Int] {
        if !selectedCanvasItemIDs.isEmpty {
            return doc.items.indices.filter { selectedCanvasItemIDs.contains(doc.items[$0].id) }
        }
        return Array(doc.items.indices)
    }

    public func arrangeCanvasGrid(spacing: Double = 24) {
        commitCanvasMutation { doc in
            let indices = targetCanvasIndices(in: doc)
            guard !indices.isEmpty else { return }

            let columns = max(Int(ceil(sqrt(Double(indices.count)))), 1)
            let startX = indices.map { doc.items[$0].x }.min() ?? 40
            let startY = indices.map { doc.items[$0].y }.min() ?? 40

            var rowY = startY
            var idxCursor = 0
            while idxCursor < indices.count {
                let rowSlice = Array(indices[idxCursor..<min(idxCursor + columns, indices.count)])
                var colX = startX
                var maxH: Double = 0
                for itemIdx in rowSlice {
                    doc.items[itemIdx].x = colX
                    doc.items[itemIdx].y = rowY
                    colX += doc.items[itemIdx].width + spacing
                    maxH = max(maxH, doc.items[itemIdx].height)
                }
                rowY += maxH + spacing
                idxCursor += columns
            }
        }
    }

    public func alignSelectedCanvasItems(_ axis: CanvasAlignAxis) {
        commitCanvasMutation { doc in
            let indices = targetCanvasIndices(in: doc)
            guard indices.count >= 2 else { return }

            switch axis {
            case .left:
                let minX = indices.map { doc.items[$0].x }.min() ?? 0
                for i in indices { doc.items[i].x = minX }
            case .centerHorizontal:
                let minX = indices.map { doc.items[$0].x }.min() ?? 0
                let maxX = indices.map { doc.items[$0].x + doc.items[$0].width }.max() ?? 0
                let midX = (minX + maxX) * 0.5
                for i in indices { doc.items[i].x = midX - doc.items[i].width * 0.5 }
            case .right:
                let maxX = indices.map { doc.items[$0].x + doc.items[$0].width }.max() ?? 0
                for i in indices { doc.items[i].x = maxX - doc.items[i].width }
            case .top:
                let minY = indices.map { doc.items[$0].y }.min() ?? 0
                for i in indices { doc.items[i].y = minY }
            case .centerVertical:
                let minY = indices.map { doc.items[$0].y }.min() ?? 0
                let maxY = indices.map { doc.items[$0].y + doc.items[$0].height }.max() ?? 0
                let midY = (minY + maxY) * 0.5
                for i in indices { doc.items[i].y = midY - doc.items[i].height * 0.5 }
            case .bottom:
                let maxY = indices.map { doc.items[$0].y + doc.items[$0].height }.max() ?? 0
                for i in indices { doc.items[i].y = maxY - doc.items[i].height }
            }
        }
    }

    public func normalizeSelectedCanvasItems(_ mode: CanvasNormalizeMode) {
        commitCanvasMutation { doc in
            let indices = targetCanvasIndices(in: doc)
            guard !indices.isEmpty else { return }

            switch mode {
            case .width:
                let avgW = indices.map { doc.items[$0].width }.reduce(0, +) / Double(indices.count)
                for i in indices {
                    let aspect = doc.items[i].aspectRatio
                    doc.items[i].width = avgW
                    doc.items[i].height = max(avgW / max(aspect, 0.05), 20)
                }
            case .height:
                let avgH = indices.map { doc.items[$0].height }.reduce(0, +) / Double(indices.count)
                for i in indices {
                    let aspect = doc.items[i].aspectRatio
                    doc.items[i].height = avgH
                    doc.items[i].width = max(avgH * aspect, 20)
                }
            case .area:
                let avgArea = indices.map { doc.items[$0].width * doc.items[$0].height }.reduce(0, +) / Double(indices.count)
                for i in indices {
                    let aspect = max(doc.items[i].aspectRatio, 0.05)
                    let newH = sqrt(avgArea / aspect)
                    let newW = newH * aspect
                    doc.items[i].width = max(newW, 20)
                    doc.items[i].height = max(newH, 20)
                }
            }
        }
    }

    public func packCanvasOptimal(spacing: Double = 20) {
        commitCanvasMutation { doc in
            let indices = targetCanvasIndices(in: doc)
            guard !indices.isEmpty else { return }

            let totalArea = indices.reduce(0.0) { $0 + doc.items[$1].width * doc.items[$1].height }
            let targetRowWidth = max(sqrt(totalArea * 1.5), indices.map { doc.items[$0].width }.max() ?? 600)
            let startX = indices.map { doc.items[$0].x }.min() ?? 40
            let startY = indices.map { doc.items[$0].y }.min() ?? 40

            let sorted = indices.sorted { doc.items[$0].height > doc.items[$1].height }
            var cursorX = startX
            var cursorY = startY
            var shelfHeight: Double = 0

            for i in sorted {
                let w = doc.items[i].width
                let h = doc.items[i].height
                if cursorX > startX && (cursorX - startX + w) > targetRowWidth {
                    cursorX = startX
                    cursorY += shelfHeight + spacing
                    shelfHeight = 0
                }
                doc.items[i].x = cursorX
                doc.items[i].y = cursorY
                cursorX += w + spacing
                shelfHeight = max(shelfHeight, h)
            }
        }
    }

    public func flipSelectedCanvasItems(horizontal: Bool) {
        guard !selectedCanvasItemIDs.isEmpty else { return }
        commitCanvasMutation { doc in
            for i in doc.items.indices where selectedCanvasItemIDs.contains(doc.items[i].id) {
                if horizontal {
                    doc.items[i].flipHorizontal.toggle()
                } else {
                    doc.items[i].flipVertical.toggle()
                }
            }
        }
    }

    public func rotateSelectedCanvasItems(byDegrees delta: Double) {
        guard !selectedCanvasItemIDs.isEmpty else { return }
        commitCanvasMutation { doc in
            for i in doc.items.indices where selectedCanvasItemIDs.contains(doc.items[i].id) {
                let next = (doc.items[i].rotationDegrees + delta).truncatingRemainder(dividingBy: 360)
                doc.items[i].rotationDegrees = next
            }
        }
    }

    public func resetSelectedCanvasItemsTransform() {
        guard !selectedCanvasItemIDs.isEmpty else { return }
        commitCanvasMutation { doc in
            for i in doc.items.indices where selectedCanvasItemIDs.contains(doc.items[i].id) {
                doc.items[i].rotationDegrees = 0
                doc.items[i].flipHorizontal = false
                doc.items[i].flipVertical = false
                let aspect = doc.items[i].aspectRatio
                doc.items[i].height = max(doc.items[i].width / max(aspect, 0.05), 20)
            }
        }
    }

    public func bringSelectedCanvasItemsToFront() {
        guard !selectedCanvasItemIDs.isEmpty else { return }
        commitCanvasMutation { doc in
            var nextZ = (doc.items.map(\.zIndex).max() ?? 0) + 1
            for i in doc.items.indices where selectedCanvasItemIDs.contains(doc.items[i].id) {
                doc.items[i].zIndex = nextZ
                nextZ += 1
            }
        }
    }

    public func triggerCanvasFitScene() {
        canvasFitSceneTrigger += 1
    }

    // MARK: - Compare Operations

    public func compareSelectedItems() {
        let items = selectedItems
        if items.count >= 2 {
            compareLeftItem = items[0]
            compareRightItem = items[1]
        } else if items.count == 1 {
            compareLeftItem = items[0]
            if let idx = filteredItems.firstIndex(where: { $0.id == items[0].id }),
               idx + 1 < filteredItems.count {
                compareRightItem = filteredItems[idx + 1]
            } else if let other = filteredItems.first(where: { $0.id != items[0].id }) {
                compareRightItem = other
            }
        }
        if isPreviewMode {
            isPreviewMode = false
            previewOrigin = .browserGrid
            showPreviewFilmstrip = false
            showPreviewInfoHUD = false
        }
        workspaceMode = .compare
    }

    public func setCompareLeft(_ item: MediaItem) {
        compareLeftItem = item
        if workspaceMode != .compare {
            workspaceMode = .compare
        }
    }

    public func setCompareRight(_ item: MediaItem) {
        compareRightItem = item
        if workspaceMode != .compare {
            workspaceMode = .compare
        }
    }

    public func swapCompareItems() {
        swap(&compareLeftItem, &compareRightItem)
    }

    // MARK: - Non-Destructive Quick Edit

    public func saveTransformedCopy(
        of item: MediaItem,
        rotateDegrees: Int = 0,
        flipH: Bool = false,
        flipV: Bool = false,
        cropRect: CGRect? = nil,
        to destinationURL: URL? = nil
    ) {
        let targetURL = destinationURL ?? editService.suggestedEditedCopyURL(for: item)
        Task {
            do {
                let saved = try await editService.saveTransformedCopy(
                    source: item.source,
                    rotateDegrees: rotateDegrees,
                    flipHorizontal: flipH,
                    flipVertical: flipV,
                    normalizedCropRect: cropRect,
                    destinationURL: targetURL
                )
                showToast(l10n.t("toast.savedCopy", saved.lastPathComponent))
                if let folder = currentContainerURL,
                   !isArchiveContainer,
                   saved.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL {
                    openFolder(folder, selectFileURL: saved)
                }
            } catch {
                showToast(l10n.t("toast.errorGeneric", error.localizedDescription))
            }
        }
    }

    public func saveRetouchedCGImage(
        _ cgImage: CGImage,
        sourceItem: MediaItem,
        recipe: RetouchRecipe? = nil,
        to destinationURL: URL? = nil
    ) {
        Task {
            await saveRetouchedCGImageAsync(cgImage, sourceItem: sourceItem, recipe: recipe, to: destinationURL)
        }
    }

    public func saveRetouchedCGImageAsync(
        _ cgImage: CGImage,
        sourceItem: MediaItem,
        recipe: RetouchRecipe? = nil,
        to destinationURL: URL? = nil
    ) async {
        let targetURL = destinationURL ?? editService.suggestedEditedCopyURL(for: sourceItem, suffix: "_retouched")
        let format = ImageEditService.inferFormat(from: targetURL)
        let engine = retouchEngine
        let editSvc = editService
        do {
            try await Task.detached(priority: .userInitiated) {
                let finalImage: CGImage
                if let recipe, !recipe.isIdentity {
                    finalImage = engine.apply(recipe: recipe, to: cgImage)
                } else {
                    finalImage = cgImage
                }
                try editSvc.saveImage(finalImage, to: targetURL, format: format, quality: 0.94)
            }.value
            showToast(l10n.t("toast.savedCopy", targetURL.lastPathComponent))
            if let folder = currentContainerURL,
               !isArchiveContainer,
               targetURL.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL {
                openFolder(folder, selectFileURL: targetURL)
            }
        } catch {
            showToast(l10n.t("toast.errorGeneric", error.localizedDescription))
        }
    }

    public func saveRetouchedCopy(
        of item: MediaItem,
        recipe: RetouchRecipe,
        to destinationURL: URL? = nil
    ) {
        Task {
            await saveRetouchedCopyAsync(of: item, recipe: recipe, to: destinationURL)
        }
    }

    public func saveRetouchedCopyAsync(
        of item: MediaItem,
        recipe: RetouchRecipe,
        to destinationURL: URL? = nil
    ) async {
        let targetURL = destinationURL ?? editService.suggestedEditedCopyURL(for: item, suffix: "_retouched")
        do {
            let saved = try await editService.saveRetouchedCopy(
                source: item.source,
                recipe: recipe,
                destinationURL: targetURL
            )
            showToast(l10n.t("toast.savedCopy", saved.lastPathComponent))
            if let folder = currentContainerURL,
               !isArchiveContainer,
               saved.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL {
                openFolder(folder, selectFileURL: saved)
            }
        } catch {
            showToast(l10n.t("toast.errorGeneric", error.localizedDescription))
        }
    }

    // MARK: - Inspector Async Refresh, Debounced Prefetch & Toasts

    private func scheduleActiveItemSideEffects() {
        activeItemSideEffectTask?.cancel()
        activeItemSideEffectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard !Task.isCancelled, let self else { return }
            if self.workspaceMode != .canvas {
                self.refreshActiveInspectorData()
            }
            self.prefetchNeighborsForActiveItem()
        }
    }

    private func prefetchNeighborsForActiveItem() {
        guard let id = activeItemID,
              let idx = filteredItems.firstIndex(where: { $0.id == id }) else {
            return
        }
        imageLoader.prefetchAround(index: idx, in: filteredItems, radius: 3)
    }

    private func refreshActiveInspectorData() {
        inspectorTask?.cancel()
        guard showInspector || (isPreviewMode && showPreviewInfoHUD) else { return }
        guard let item = inspectedMediaItem else {
            activeMetadata = nil
            activeHistogram = .empty
            return
        }

        let source = item.source
        let loader = imageLoader
        inspectorTask = Task {
            async let meta = loader.extractMetadata(for: source)
            async let hist = loader.computeHistogram(for: source)
            let (resolvedMeta, resolvedHist) = await (meta, hist)
            guard !Task.isCancelled else { return }
            self.activeMetadata = resolvedMeta
            self.activeHistogram = resolvedHist
            if let meta = resolvedMeta, meta.pixelWidth > 0, meta.pixelHeight > 0 {
                let size = CGSize(width: meta.pixelWidth, height: meta.pixelHeight)
                if let idx = self.allItems.firstIndex(where: { $0.id == item.id }),
                   self.allItems[idx].pixelSize != size {
                    self.allItems[idx].pixelSize = size
                }
                if let idx = self.filteredItems.firstIndex(where: { $0.id == item.id }),
                   self.filteredItems[idx].pixelSize != size {
                    self.filteredItems[idx].pixelSize = size
                }
            }
        }
    }

    public func showToast(
        _ message: String,
        canUndo: Bool = false,
        undoLabel: String? = nil,
        undoAction: (() -> Void)? = nil
    ) {
        toastDismissTask?.cancel()
        toastMessage = message
        toastCanUndo = canUndo || undoAction != nil
        toastUndoLabel = undoLabel ?? (toastCanUndo ? l10n.t("common.undo") : nil)
        toastUndoAction = undoAction
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 4_800_000_000)
            guard !Task.isCancelled else { return }
            self.toastMessage = nil
            self.toastCanUndo = false
            self.toastUndoLabel = nil
            self.toastUndoAction = nil
        }
    }

    public func performToastUndo() {
        let action = toastUndoAction
        let fallbackFileUndo = toastCanUndo && action == nil
        dismissToast()
        if let action {
            action()
        } else if fallbackFileUndo {
            undoLastFileOperation()
        }
    }

    public func dismissToast() {
        toastDismissTask?.cancel()
        toastMessage = nil
        toastCanUndo = false
        toastUndoLabel = nil
        toastUndoAction = nil
    }
}
