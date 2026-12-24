# LoopView Architecture & Public API Contract

This document is the single source of truth for module interfaces, shared models, state store APIs, and canonical localization keys across `LoopViewCore` and `LoopView`.

## 1. SwiftPM Package & Target Layout

- **Swift tools version**: `5.10`, platform `macOS 14+` (`arm64` native).
- **Library Target**: `LoopViewCore` (`Sources/LoopView`, excluding `App/`, copying `Resources/Locales`, linking `libz`).
  - Contains `Models/`, `Services/`, `State/`, `Canvas/`, `UI/`.
- **Executable Target**: `LoopView` (`Sources/LoopView/App`, depends on `LoopViewCore`).
  - Contains `App/LoopViewApp.swift` importing `LoopViewCore`.
- **Test Target**: `LoopViewTests` (`Tests/LoopViewTests`, depends on `LoopViewCore`).
- **Resource Bundle Name**: `LoopView_LoopViewCore.bundle` (with `Locales/<code >.json`). `L10n` checks `.app/Contents/Resources/<bundle>`, `.app/<bundle>`, `.app/Contents/Resources/Locales/`, and `Bundle.module`.

---

## 2. Core Models (`Sources/LoopView/Models/`)

### `MediaItem.swift`
- `public enum MediaSource: Hashable, Codable, Sendable`
  - `.file(URL)`
  - `.archiveEntry(archiveURL: URL, entryPath: String)`
  - Properties: `displayName`, `fileExtension`, `canonicalKey`, `fileURL`, `archiveContainerURL`, `isArchiveEntry`
- `public enum ReviewStatus: String, CaseIterable, Codable, Sendable, Identifiable`
  - `.none`, `.approved`, `.maybe`, `.rejected`
  - Properties: `sfSymbolName`, `localizationKey`
- `public enum ColorTag: String, CaseIterable, Codable, Sendable, Identifiable`
  - `.none`, `.red`, `.orange`, `.yellow`, `.green`, `.blue`, `.purple`
  - Properties: `localizationKey`, `hexColor`, `nsColor`
- `public struct ReviewMetadata: Codable, Hashable, Sendable`
  - `status: ReviewStatus`, `rating: Int` (`0...5`), `colorTag: ColorTag`, `updatedAt: Date`, `isEmpty: Bool`
- `public struct ImageHistogram: Hashable, Sendable`
  - `red: [Int]`, `green: [Int]`, `blue: [Int]`, `luminance: [Int]` (256 bins each), `maxCount: Int`, `isEmpty: Bool`, `static let empty`
- `public struct ImageMetadata: Hashable, Sendable`
  - `pixelWidth`, `pixelHeight`, `fileSize`, `format`, `colorSpace`, `bitDepth`, `dpi`, `cameraMake`, `cameraModel`, `lensModel`, `iso`, `aperture`, `shutterSpeed`, `focalLength`, `dateTaken`
  - Computed: `megapixels`, `dimensionsText`, `formattedFileSize`, `formattedCamera`
- `public struct MediaItem: Identifiable, Hashable, Sendable`
  - `id: String` (`source.canonicalKey`), `source: MediaSource`, `name: String`, `fileExtension: String`, `fileSize: Int64`, `modifiedDate: Date?`, `pixelSize: CGSize?`, `review: ReviewMetadata`
  - Static helpers: `supportedImageExtensions`, `supportedArchiveExtensions`, `boardFileExtension`, `isSupportedImage(url:)`, `isSupportedImage(path:)`, `isSupportedArchive(url:)`, `isBoardFile(url:)`
- `public struct PickedColor: Equatable, Hashable, Sendable`
  - `r`, `g`, `b`, `a` (`0...255`), `hexString` (`#RRGGBB`), `rgbString` (`RGB(r, g, b)`), `nsColor`
- `public enum BrowserColorFilter: String, CaseIterable, Identifiable, Codable, Sendable` (v1.5.0): `.all`, `.none` (untagged only), `.red`, `.orange`, `.yellow`, `.green`, `.blue`, `.purple` (`localizationKey`, `colorTag`, `hexColor`, `nsColor`)
- `public enum BrowserFilterStatus`: `.all`, `.approved`, `.maybe`, `.rejected`, `.unreviewed`
- `public enum BrowserSortOrder`: `.nameAsc`, `.nameDesc`, `.dateDesc`, `.dateAsc`, `.sizeDesc`, `.ratingDesc`

### `CanvasBoard.swift`
- `public struct CanvasItem: Identifiable, Codable, Hashable, Sendable`
  - `id: UUID`, `source: MediaSource`, `displayName: String`
  - `x`, `y`, `width`, `height`, `naturalWidth`, `naturalHeight: Double`, `fileSize: Int64` (v1.4.0 backward-compatible Codable default `0`)
  - `rotationDegrees: Double`, `flipHorizontal: Bool`, `flipVertical: Bool`, `zIndex: Int`, `opacity: Double`, `isLocked: Bool`
  - `embeddedImageBase64: String?`, `bookmarkDataBase64: String?`
  - Computed: `position: CGPoint`, `size: CGSize`, `frame: CGRect`, `center: CGPoint`, `aspectRatio: Double`
- `public struct CanvasViewportState: Codable, Hashable, Sendable`
  - `offsetX: Double`, `offsetY: Double`, `zoom: Double`, `offset: CGPoint`
- `public struct CanvasBoardDocument: Codable, Equatable, Sendable`
  - `schemaVersion: Int`, `id: UUID`, `name: String`, `createdAt: Date`, `updatedAt: Date`, `viewport: CanvasViewportState`, `items: [CanvasItem]`, `boundingRect: CGRect?`
- `public enum CanvasAlignAxis`: `.left`, `.centerHorizontal`, `.right`, `.top`, `.centerVertical`, `.bottom`
- `public enum CanvasNormalizeMode`: `.width`, `.height`, `.area`

### `AppSettings.swift`
- `public enum AppWorkspaceMode`: `.browser`, `.canvas`, `.compare`
- `public enum CompareLayoutMode`: `.sideBySide`, `.splitCurtain`
- `public enum GesturePreset`: `.macNative`, `.modeAdaptive`, `.classicWheel`
- `public enum AppAppearance`: `.dark`, `.light`, `.system`
- `public enum AppLanguage`: `.system`, `.zhHans`, `.zhHant`, `.en`, `.ja`, `.ko`, `.es`, `.fr`, `.de`, `.pt`, `.ru` (`supportedLocaleCodes`, `nativeDisplayName`)
- `public struct FavoriteFolder: Identifiable, Codable, Hashable, Sendable` (`id`, `name`, `path`, `url`)
- `public enum ImageExportFormat`: `.jpeg`, `.png`, `.heic`, `.tiff`
- `public struct BatchExportOptions`: `format`, `quality`, `maxEdgePixels`, `outputDirectory`, `filenamePrefix`, `filenameSuffix`
- `public enum BrowserLayoutMode: String, Codable, CaseIterable, Identifiable, Sendable` (v1.2.0): `.justified` (default), `.uniformGrid`, `.masonry` (`sfSymbolName`, `localizationKey`)
- `public struct AppSettings` (v1.6.0 backward-compatible Codable): `language`, `appearance`, `gesturePreset`, `invertZoom`, `enableTwoFingerRotate` (`true`), `alwaysOnTop`, `showCanvasGrid`, `compareSyncZoom`, `thumbnailSize`, `favoriteFolders`, `recentBoardPaths`, `enableTwoFingerDoubleTapRemove` (`true`), `autoAdvanceOnReview` (`false`), `autoCheckUpdates` (`true`), `autoDownloadUpdates` (`true`), `restoreLastSession` (`true`), `browserSplitRatio` (`0.58`), `browserLayoutMode` (`.justified`), `showBrowserCanvasDock` (`true`), `recentContainerPaths` (`[]`), `enableSoundEffects` (`true`), `soundEffectsVolume` (`0.65`, clamped `0.0...1.0`), `enableUIAnimations` (`true`), `openImageFilesInPreviewMode` (`true`), `previewAutoResizeWindowOnNavigate` (`false`)

### `ShortcutModels.swift` (v1.1.0)
- `public enum ShortcutCategory`: `.navigation`, `.browserReview`, `.canvas`, `.viewTools`, `.fileWindow`
- `public enum ShortcutScope`: `.global`, `.browser`, `.canvas` (`conflicts(with:)`)
- `public enum ShortcutAction` (29 actions):
  - Navigation: `modeBrowser`, `modeCanvas`, `modeCompare`, `prevImage`, `nextImage`, `toggleBrowserFullPreview`
  - Browser/Review: `markApproved`, `markMaybe`, `markRejected`, `rate0`..`rate5`, `moveToTrash`, `sendToCanvas`, `compareSelected`
  - Canvas: `canvasFitScene`, `canvasGridArrange`, `canvasNormalizeSize`, `canvasRemoveSelected`, `canvasQuickPeek`, `toggleCanvasPureFullscreen` (`⌘⇧F`, v1.5.0)
  - View/Tools: `toggleInspector`, `toggleGrayscale`, `toggleColorPicker`, `toggleAlwaysOnTop`
  - File/Window: `showHelpGuide`, `newWindow`, `checkForUpdates`
  - Properties: `category`, `scope`, `localizationKey`, `defaultCombo`, `static func actions(in:)`
- `public struct KeyModifierFlags: OptionSet, Codable, Hashable, Sendable`: `.command`, `.shift`, `.option`, `.control`, `init(nsFlags:)`, `nsModifierFlags`, `displayGlyphs`
- `public struct KeyCombo: Codable, Equatable, Hashable, Sendable`: `key`, `modifiers`, `init?(event:)`, `displayKeyGlyph`, `displayString`, `matches(event:)`

---

## 3. Core Services (`Sources/LoopView/Services/`)

- **`L10n`** (`LocalizationManager.swift`, `@MainActor ObservableObject`):
  - `L10n.shared`, `selectedLanguage`, `effectiveLocaleCode`, `strings`
  - `setLanguage(_:)`, `t(_ key: String) -> String`, `t(_ key: String, _ args: CVarArg...) -> String`
  - `loadDictionary(for code: String) -> [String: String]?`
  - `static func resolveSystemLocaleCode(preferredLanguages:) -> String`
  - Posts `Notification.Name.looopLanguageDidChange` on change.
- **`SettingsStore`** (`SettingsStore.swift`, v1.1.0+, `@MainActor ObservableObject`):
  - `SettingsStore.shared`, `twoFingerRotateMigrationKey` (`"looop.migrated.twoFingerRotateDefault.v13"`), `@Published var settings: AppSettings`, `update(_:)` — syncs settings across multiple windows and performs one-time v1.3.0 default migration enabling `enableTwoFingerRotate` once while respecting subsequent manual toggle-off.
- **`SoundEffectService`** (`SoundEffectService.swift`, v1.3.0, `@MainActor NSObject, NSSoundDelegate`):
  - `public enum StudioSoundEffect: String, CaseIterable, Sendable`: `.canvasRemove`, `.canvasAdd`, `.canvasClear`, `.approve`, `.maybe`, `.reject`, `.undo`, `.snap`, `.trash`
  - `SoundEffectService.shared`, `cooldownInterval` (`0.045s`)
  - `play(_ effect: StudioSoundEffect, forcePreview: Bool = false)` — procedural 44.1kHz 16-bit mono PCM WAV playback via `NSSound(data:)` respecting `enableSoundEffects` & `soundEffectsVolume` with 45ms per-effect cooldown.
  - `nonisolated func wavData(for effect: StudioSoundEffect) -> Data` — cached in-memory WAV bytes.
- **`ShortcutManager`** (`ShortcutManager.swift`, v1.1.0, `@MainActor ObservableObject`):
  - `ShortcutManager.shared`, custom `init(userDefaults:storageKey:)` for tests
  - `@Published var overrides: [ShortcutAction: KeyCombo]`
  - `combo(for:)`, `isCustomized(_:)`, `setCombo(_:for:)`, `conflicts(for:excluding:)`, `resetAction(_:)`, `resetAll()`
  - `matchAction(for event: NSEvent, allowedActions: Set<ShortcutAction>? = nil) -> ShortcutAction?`
  - `matchAction(for combo: KeyCombo, allowedActions: Set<ShortcutAction>? = nil) -> ShortcutAction?`
- **`DefaultViewerService`** (`DefaultViewerService.swift`, v1.4.0, `@MainActor ObservableObject`):
  - `DefaultViewerService.shared`, `managedImageContentTypes: [UTType]` (`.jpeg`, `.png`, `.webP`, `.heic`, `.gif`, `.tiff`, `.bmp`, `.rawImage`, `public.avif`)
  - `@Published var isDefaultViewer: Bool`, `@Published var isApplying: Bool`
  - `isLoopViewDefaultForCommonImages() -> Bool`, `refreshStatus() -> Bool`, `setLoopViewAsDefault() async -> DefaultViewerResult`, `restoreSystemPreviewAsDefault() async -> DefaultViewerResult`
- **`UpdateService`** (`UpdateService.swift`, v1.1.0+, `@MainActor ObservableObject`):
  - Canonical repo: `cafeteaorme/LoopView` (`repositoryURL`, `releasesPageURL`, `latestReleaseAPIURL`), fallback version `"1.6.0"`
  - Progress callbacks throttled (`>= 1%` or `10 Hz`) to eliminate main-thread redraw storms during downloads.
- **`FolderScannerService`** (`FolderScannerService.swift`, v1.5.0):
  - `FolderScannerService.shared`
  - Thresholds: `browserCountThreshold = 500`, `browserBytesThreshold = 2_000_000_000`, `canvasCountThreshold = 60`, `canvasBytesThreshold = 500_000_000`
  - Models: `ScannedImageEntry`, `FolderScanTarget` (`.browser`/`.canvas`), `LargeFolderLoadChoice` (`.loadAll`/`.topLevelOnly`/`.loadCapped(Int)`/`.cancel`), `FolderScanSummary` (`exceedsThreshold`, `formattedTotalSize`, `recommendedCap`, `hasSubdirectories`)
  - `scanFolder(at:targetMode:selectFileURL:switchMode:canvasWorldPoint:autoFitCanvas:showFeedback:) -> FolderScanSummary` (lightweight recursive scan, skips hidden files & packages, zero pixel decoding)
  - `scanTopLevelOnly(at:) -> [ScannedImageEntry]`
  - `@Published var state: UpdateState` (`.idle`, `.checking`, `.upToDate(current:)`, `.available(ReleaseInfo)`, `.downloading(progress:release:)`, `.readyToInstall(downloadedURL:release:sha256Verified:)`, `.installing`, `.failed(String)`)
  - `currentVersion`, `lastCheckedAt`
  - `static func isNewerVersion(_ candidate: String, than current: String) -> Bool`
  - `static func selectBestAsset(from:) -> (download: ReleaseAsset?, checksum: ReleaseAsset?)`
  - `static func parseSHA256(from:expectedFilename:) -> String?`
  - `static func computeSHA256(of:) throws -> String`
  - `checkForUpdates(silent: Bool = false)`, `downloadUpdate(_:)`, `cancelDownload()`, `installAndRelaunch()`, `revealDownloadedInFinder()`, `openReleasesPage()`
- **`SessionStore`** (`SessionStore.swift`, v1.1.0):
  - `SessionStore.shared`, custom `init(directoryURL:)` for tests
  - `WindowFrameRect`, `SessionSnapshot`
  - `loadSession()`, `saveSession(_:)`, `clearSession()`, `saveAutosaveBoard(_:)`, `loadAutosaveBoard()`, `clearAutosaveBoard()`
- **`ImageLoaderService`** (`ImageLoaderService.swift`):
  - `ImageLoaderService.shared`, custom `init(archiveService:diskCacheDirectory:maxDiskCacheBytes:)` for tests
  - 4-way bounded `AsyncConcurrencyLimiter` actor throttling thumbnail/downsampled decodes so large grids never saturate CPU or starve UI clicks
  - Disk thumbnail cache in `~/Library/Caches/LoopView/thumbs/` (~200 MB LRU cap, SHA256-keyed off-main-thread), cooperative cancellable decoding on dedicated `decodeQueue`, screen-sized neighbor prefetching (`prefetchAround(index:in:radius:3)` decoding `360px` + `1600px` max, concurrency `<= 2`, never full-res), alpha-preserving Rec.709 `makeGrayscaleImage(from:)`, automatic memory-pressure cleanup
  - `loadThumbnail(for source: MediaSource, maxPixelSize: Int = 360) async -> NSImage?`
  - `loadFullImage(for source: MediaSource) async -> NSImage?`
  - `loadCGImage(for source: MediaSource, maxPixelSize: Int? = nil) async -> CGImage?`
  - `loadImageData(for source: MediaSource) async -> Data?`
  - `nonisolated func probePixelSize(for source: MediaSource) -> CGSize?` (v1.2.0: fast header-only dimension probe via `CGImageSourceCopyPropertiesAtIndex`, accounts for EXIF orientation `5...8`, zero pixel decoding)
  - `extractMetadata(for source: MediaSource) async -> ImageMetadata?`
  - `computeHistogram(for image: CGImage) -> ImageHistogram`
  - `computeHistogram(for source: MediaSource) async -> ImageHistogram`
  - `sampleColor(in image: CGImage, atNormalizedPoint point: CGPoint) -> PickedColor?`
  - `sampleColor(in image: CGImage, atPixelX x: Int, y: Int) -> PickedColor?`
  - `makeGrayscaleImage(from image: CGImage) -> CGImage?`
  - `computeDiskCacheKey(for:maxPixelSize:)`, `diskCacheByteSize()`, `pruneDiskCacheIfNeeded()`, `clearMemoryCaches()`, `clearDiskCache()`, `clearCaches()`
- **`ArchiveService`** (`ArchiveService.swift`):
  - `ArchiveService.shared`
  - `mtime`/`fileSize` cache signature invalidation, encrypted-entry detection (`ArchiveError.encryptedArchiveNotSupported`), and `decodeEntryFilename(_:utf8Flag:)` with UTF-8 -> GB18030/GBK -> CP437 -> Latin1 fallback
  - `listImageEntries(in archiveURL: URL) throws -> [ArchiveEntryInfo]`
  - `extractEntry(path: String, from archiveURL: URL) throws -> Data`
  - `invalidateCache(for archiveURL: URL? = nil)`
- **`ReviewStore`** (`ReviewStore.swift`):
  - `ReviewStore.shared`, custom `init(storageURL: URL?)` for isolated tests
  - Non-blocking debounced background JSON persistence (`ioQueue`, flushes on `willTerminateNotification` or `flushSync()`)
  - Single & batch CRUD: `metadata(for:)`, `setStatus(_:for:)`, `setStatus(_:forIDs:)`, `setRating(_:for:)`, `setRating(_:forIDs:)`, `setColorTag(_:for:)`, `setColorTag(_:forIDs:)`, `setMetadata(_:for:)`, `allRecords()`, `clearAll()`, `flushSync()`
  - `recycleToTrash(urls:) async throws -> FileOperationRecord`
  - `moveFiles(urls:to:) throws -> FileOperationRecord` (preserves partial-move undo on mid-batch error)
  - `copyFiles(urls:to:) throws -> FileOperationRecord`
  - `undoLastFileOperation() throws -> FileOperationRecord?`
  - `revealInFinder(source:)`
- **`CanvasBoardStore`** (`CanvasBoardStore.swift`):
  - `CanvasBoardStore.shared`
  - `save(board: CanvasBoardDocument, to url: URL, embedImages: Bool = false) throws`
  - `load(from url: URL) throws -> CanvasBoardDocument`
  - `recordSnapshot(_ board: CanvasBoardDocument)`
  - `undo(current: CanvasBoardDocument) -> CanvasBoardDocument?`
  - `redo(current: CanvasBoardDocument) -> CanvasBoardDocument?`
  - `canUndo`, `canRedo`, `clearHistory()`
- **`ImageEditService`** (`ImageEditService.swift`):
  - `ImageEditService.shared`
  - `transform(image: CGImage, rotateDegrees: Int, flipHorizontal: Bool, flipVertical: Bool, normalizedCropRect: CGRect?) -> CGImage?`
  - `resizeIfNeeded(image: CGImage, maxEdgePixels: Int?) -> CGImage`
  - `saveImage(_ image: CGImage, to url: URL, format: ImageExportFormat, quality: Double) throws`
  - `saveTransformedCopy(source: MediaSource, rotateDegrees: Int, flipHorizontal: Bool, flipVertical: Bool, normalizedCropRect: CGRect?, format: ImageExportFormat?, quality: Double, destinationURL: URL) async throws -> URL`
  - `batchExport(items: [MediaItem], options: BatchExportOptions, progress: (@Sendable (Int, Int) -> Void)?) async throws -> [URL]`

---

## 4. Application State Store (`Sources/LoopView/State/AppStore.swift` & `LiveStateObjects.swift`)

- **`PreviewReviewFlash`** (`LiveStateObjects.swift`, v1.6.0): `id`, `symbolName`, `labelKey`, `accentHex`, `starCount: Int?`.
- **`LiveHUDState`** (`LiveStateObjects.swift`, v1.5.0+, `@MainActor ObservableObject`, owned as `store.hudState`, NEVER forwarded into `AppStore.objectWillChange`):
  - `canvasZoomPercent`, `compareZoomPercent`, `previewZoomPercent`, `previewReviewFlash`, `isCanvasImporting`, `loadingMessage`, `toastMessage`, `toastCanUndo`, `toastUndoLabel`, `toastUndoAction`.
- **`InspectorLiveState`** (`LiveStateObjects.swift`, v1.5.0, `@MainActor ObservableObject`, owned as `store.inspectorState`, NEVER forwarded into `AppStore.objectWillChange`):
  - `pickedColor`, `pickedColorHex`, `activeMetadata`, `activeHistogram`.

`@MainActor public final class AppStore: ObservableObject`
- `public enum PreviewEntryOrigin: String, Codable, Sendable`: `.finderLaunch`, `.browserGrid`.
- Multi-window ready: instantiate `AppStore()` per window (sharing `SettingsStore.shared`, `L10n.shared`, `ShortcutManager.shared`, `UpdateService.shared`, `ImageLoaderService.shared`, `ReviewStore.shared`, `SessionStore.shared`), or use `AppStore.shared` for the primary window.
- Holds `workspaceMode`, `isCanvasPureFullscreen` (`toggleCanvasPureFullscreen()`, `exitCanvasPureFullscreen()`), `pendingLargeFolderAlert: FolderScanSummary?` (`resolveLargeFolderAlert(_:)`), `isPreviewMode`, `previewOrigin`, `showPreviewFilmstrip`, `showPreviewInfoHUD` (triggers Inspector refresh when toggled on), `previewAspectFitTrigger`, `previewCloseWindowTrigger`, `previewToggle100Trigger`, `previewResetFitTrigger`, `previewRotateCWTrigger`, `previewRotateCCWTrigger`, `currentContainerURL`, `isArchiveContainer`, `allItems`, `filteredItems`, `selectedItemIDs`, `selectionAnchorID`, `activeItemID`, `activeItem`, `inspectedMediaItem` (follows Browser/Canvas/Compare selection!), `selectedItems`, `isSinglePreviewExpanded`, `approvedCount`, `rejectedCount`, `maybeCount`.
- Preview Mode helpers & actions (v1.6.0):
  - `nonisolated static func computeAspectFittedWindowSize(imageSize: CGSize, visibleFrame: CGRect) -> CGSize` (bounded inside `42%...84%` of `visibleFrame`, min `420×320`).
  - `enterPreviewMode(for:origin:)`, `exitPreviewMode()`, `expandPreviewToWorkspace()`.
  - `openURLs(_:)` enters `.finderLaunch` Preview Mode when `settings.openImageFilesInPreviewMode` is true; `setReviewStatus`/`setRating` support `autoAdvanceOnReview` + 950ms `previewReviewFlash` in Preview Mode; `sendSelectedToCanvas()` & `compareSelectedItems()` cleanly exit Preview Mode.
- `public enum BrowserSelectionMode`: `.replace`, `.toggle`, `.range`.
- Holds filter/sort state: `filterStatus`, `filterMinRating`, `filterColor: BrowserColorFilter` (plus backward-compatible `filterColorTag: ColorTag`), `searchQuery`, `sortOrder`.
- Holds tool/UI state: `showInspector` (skips Inspector extraction while hidden; refreshes on reveal), `showSettingsSheet`, `cropTargetItem: MediaItem?` + `openCropSheet(for:)` (safe `.sheet(item:)` binding preventing empty blocking sheets), `showCropSheet`, `showBatchExportSheet`, `showHelpGuideSheet`, `showAboutUpdateSheet`, `isGrayscalePreview`, `isColorPickerActive`, `settings`, `isLoadingFolder`, `errorMessage`, plus zero-cascade delegated properties to `hudState` & `inspectorState`.
- Holds canvas state: `board`, `currentBoardURL`, `selectedCanvasItemIDs`, `canvasFitSceneTrigger`, `canvasResetZoomTrigger`, `canvasQuickPeekItemID`, `canvasQuickPeekItem`, `canUndoCanvas`, `canRedoCanvas`.
- Holds compare state: `compareLeftItem`, `compareRightItem`, `compareLayoutMode`, `compareCurtainPosition`, `compareResetViewTrigger`.
- Services exposed: `imageLoader`, `archiveService`, `reviewStore`, `boardStore`, `editService`, `l10n`, `settingsStore`, `shortcutManager`, `updateService`, `sessionStore`, `soundService`, `defaultViewerService`, `folderScanner`.
- Streaming & performance hardening (v1.5.0): recursive folder scan with large-folder guard (`>500`/`>2GB` Browser, `>60`/`>500MB` Canvas), Browser streaming batches (first 60 immediately, then 150-item chunks), decoupled `hudState` & `inspectorState`, zero main-thread disk I/O in `inspectedMediaItem`/`saveWindowFrame`/`saveBoard`/`addURLsToCanvas`/`addMediaItemsToCanvas`, ~90ms debounced `activeItemID` side effects, instant Finder target image preview, monotonic `containerLoadToken`, 300ms rapid-click canvas-add dedup.
- Key methods: `openURLs(_:)`, `openFolder(_:selectFileURL:switchMode:)` (probes `pixelSize` via header, resets Compare slots on new container, records recent container), `openArchive(_:selectFilename:switchMode:)` (resets Compare slots on new container, records recent container), `removeRecentContainer(_:)`, `clearRecentContainers()`, `openBoard(from:)`, `saveBoard(to:embedImages:)`, `newEmptyBoard()`, `restoreLastSessionIfNeeded(skipIfContentLoaded:)`, `saveWindowFrame(_:)`, `savedWindowFrame()`, `promptOpenFolder()` (in Canvas mode imports folder directly to Canvas + auto-fit!), `promptAddFolderToCanvas()`, `promptOpenArchive()`, `promptOpenBoard()`, `promptSaveBoard()`, `promptAddImagesToCanvas()`, `promptMoveAllApproved()`, `selectItem(_:mode:)` (`.replace`/`.toggle`/`.range`), `selectItem(_:extending:)`, `setSelection(_:activeID:)` (marquee selection), `selectNextItem()`, `selectPreviousItem()`, `setReviewStatus(_:for:)` (works in Browser & Canvas; respects `autoAdvanceOnReview`), `setRating(_:for:)`, `setColorTag(_:for:)`, `recycleSelectedToTrash()`, `trashAllRejected()`, `moveAllApproved(to:)`, `moveSelected(to:)`, `copySelected(to:)`, `undoLastFileOperation()`, `revealInFinder(_:)`, `revealSourceInFinder(_:)`, `addFavoriteFolder(_:)`, `removeFavoriteFolder(_:)`, `sendSelectedToCanvas()`, `addMediaItemsToCanvas(_:at:switchToCanvas:showFeedback:autoFit:)`, `addURLsToCanvas(_:at:autoFitIfEmptyOrRequested:showFeedback:)`, `clearCanvas()` (undoable with clickable Undo toast), `commitCanvasMutation(recordUndo:_:)`, `updateCanvasViewport(_:)`, `removeSelectedCanvasItems()`, `removeCanvasItems(ids:)` (with clickable Undo toast!), `toggleCanvasQuickPeek()`, `dismissCanvasQuickPeek()`, `undoCanvas()`, `redoCanvas()`, `arrangeCanvasGrid(spacing:)`, `alignSelectedCanvasItems(_:)`, `normalizeSelectedCanvasItems(_:)`, `packCanvasOptimal(spacing:)`, `flipSelectedCanvasItems(horizontal:)`, `rotateSelectedCanvasItems(byDegrees:)`, `resetSelectedCanvasItemsTransform()`, `bringSelectedCanvasItemsToFront()`, `triggerCanvasFitScene()`, `compareSelectedItems()`, `setCompareLeft(_:)`, `setCompareRight(_:)`, `swapCompareItems()`, `saveTransformedCopy(of:rotateDegrees:flipH:flipV:cropRect:to:)`, `updateSettings(_:)`, `setLanguage(_:)`, `setAppearance(_:)`, `toggleAlwaysOnTop()`, `toggleGrayscale()`, `toggleColorPicker()`, `setPickedColor(_:)`, `showToast(_:canUndo:undoLabel:undoAction:)`, `performToastUndo()`.

---

## 5. Expected Canvas Representable Signatures (`Sources/LoopView/Canvas/`)

To keep `canvas-ui` and `browser-ui` aligned:
- `public struct CanvasViewRepresentable: NSViewRepresentable`
  - `public init(store: AppStore)`
- `public struct CompareViewRepresentable: NSViewRepresentable`
  - `public init(store: AppStore)`
- `public struct SingleImageViewRepresentable: NSViewRepresentable`
  - `public init(store: AppStore, item: MediaItem?)`

---

## 6. Canonical Localization Keys (10 Languages)

All 10 JSON files under `Sources/LoopView/Resources/Locales/` (`zh-Hans.json`, `zh-Hant.json`, `en.json`, `ja.json`, `ko.json`, `es.json`, `fr.json`, `de.json`, `pt.json`, `ru.json`) MUST implement 100% of these keys with zero UI emoji:

### App & Workspace Modes
- `app.name`
- `app.tagline`
- `mode.browser`
- `mode.canvas`
- `mode.compare`

### Toolbar
- `toolbar.openFolder`
- `toolbar.openArchive`
- `toolbar.sendToCanvas`
- `toolbar.compareSelected`
- `toolbar.alwaysOnTop`
- `toolbar.grayscale`
- `toolbar.eyedropper`
- `toolbar.inspector`
- `toolbar.settings`
- `toolbar.export`

### Native Menus
- `menu.file`
- `menu.file.openFolder`
- `menu.file.openArchive`
- `menu.file.newBoard`
- `menu.file.openBoard`
- `menu.file.saveBoard`
- `menu.file.saveBoardAs`
- `menu.file.batchExport`
- `menu.view`
- `menu.view.toggleInspector`
- `menu.view.toggleGrayscale`
- `menu.view.toggleEyedropper`
- `menu.view.toggleAlwaysOnTop`
- `menu.view.toggleGrid`
- `menu.view.fitScene`
- `menu.review`
- `menu.review.approve`
- `menu.review.reject`
- `menu.review.maybe`
- `menu.review.clearStatus`
- `menu.review.rate`
- `menu.review.moveToTrash`

### Browser
- `browser.source.title`
- `browser.source.none`
- `browser.source.archiveBadge`
- `browser.source.itemCount` (format `%d`)
- `browser.source.filteredCount` (format `%d`, `%d`)
- `browser.filter.title`
- `browser.filter.searchPlaceholder`
- `browser.filter.minRating`
- `browser.filter.colorTag`
- `browser.filter.reset`
- `browser.favorites.title`
- `browser.favorites.add`
- `browser.favorites.empty`
- `browser.favorites.moveHint`
- `browser.favorites.remove`
- `browser.empty.title`
- `browser.empty.subtitle`
- `browser.empty.noMatches`
- `browser.preview.toggleSplit`
- `browser.preview.selectHint`
- `browser.context.sendToCanvas`
- `browser.context.setCompareLeft`
- `browser.context.setCompareRight`
- `browser.context.revealInFinder`
- `browser.context.moveToTrash`
- `browser.context.cropSaveAs`
- `browser.context.batchExport`

### Filters, Sort, Review & Tags
- `filter.status.all`
- `filter.status.approved`
- `filter.status.maybe`
- `filter.status.rejected`
- `filter.status.unreviewed`
- `sort.label`
- `sort.nameAsc`
- `sort.nameDesc`
- `sort.dateDesc`
- `sort.dateAsc`
- `sort.sizeDesc`
- `sort.ratingDesc`
- `review.status.none`
- `review.status.approved`
- `review.status.maybe`
- `review.status.rejected`
- `review.tag.none`
- `review.tag.red`
- `review.tag.orange`
- `review.tag.yellow`
- `review.tag.green`
- `review.tag.blue`
- `review.tag.purple`

### Canvas Mode & Context Menu
- `canvas.empty.title`
- `canvas.empty.subtitle`
- `canvas.toolbar.addImages`
- `canvas.toolbar.arrangeGrid`
- `canvas.toolbar.packOptimal`
- `canvas.toolbar.normalizeHeight`
- `canvas.toolbar.normalizeWidth`
- `canvas.toolbar.normalizeSize`
- `canvas.toolbar.fitScene`
- `canvas.toolbar.saveBoard`
- `canvas.toolbar.openBoard`
- `canvas.toolbar.removeSelected`
- `canvas.toolbar.undo`
- `canvas.toolbar.redo`
- `canvas.menu.arrangeGrid`
- `canvas.menu.packOptimal`
- `canvas.menu.alignLeft`
- `canvas.menu.alignCenter`
- `canvas.menu.alignTop`
- `canvas.menu.normalizeWidth`
- `canvas.menu.normalizeHeight`
- `canvas.menu.normalizeSize`
- `canvas.menu.flipHorizontal`
- `canvas.menu.flipVertical`
- `canvas.menu.rotateCW`
- `canvas.menu.rotateCCW`
- `canvas.menu.resetTransform`
- `canvas.menu.bringToFront`
- `canvas.menu.removeFromCanvas`
- `canvas.menu.revealInFinder`

### Compare Mode
- `compare.mode.sideBySide`
- `compare.mode.splitCurtain`
- `compare.syncZoom`
- `compare.swap`
- `compare.resetView`
- `compare.leftBadge`
- `compare.rightBadge`
- `compare.empty.title`
- `compare.empty.subtitle`
- `compare.filmstrip.setLeft`
- `compare.filmstrip.setRight`
- `compare.noSlotImage`

### Inspector
- `inspector.title`
- `inspector.noSelection`
- `inspector.section.file`
- `inspector.section.exif`
- `inspector.section.histogram`
- `inspector.section.colorPicker`
- `inspector.section.review`
- `inspector.section.quickEdit`
- `inspector.field.name`
- `inspector.field.dimensions`
- `inspector.field.megapixels`
- `inspector.field.size`
- `inspector.field.format`
- `inspector.field.colorSpace`
- `inspector.field.camera`
- `inspector.field.lens`
- `inspector.field.iso`
- `inspector.field.aperture`
- `inspector.field.shutter`
- `inspector.field.focalLength`
- `inspector.colorPicker.hint`
- `inspector.colorPicker.copyHex`
- `inspector.colorPicker.copyRGB`
- `inspector.edit.rotateLeft`
- `inspector.edit.rotateRight`
- `inspector.edit.flipH`
- `inspector.edit.flipV`
- `inspector.edit.cropSaveAs`
- `inspector.edit.batchExport`
- `inspector.edit.revealInFinder`

### Crop & Batch Export Sheets
- `crop.title`
- `crop.aspect.free`
- `crop.aspect.square`
- `crop.aspect.fourThree`
- `crop.aspect.sixteenNine`
- `crop.reset`
- `crop.saveAs`
- `crop.note`
- `export.title`
- `export.scope`
- `export.scope.selected` (format `%d`)
- `export.scope.approved` (format `%d`)
- `export.scope.allFiltered` (format `%d`)
- `export.format`
- `export.quality`
- `export.resize`
- `export.resize.original`
- `export.destination`
- `export.chooseFolder`
- `export.start`
- `export.progress` (format `%d`, `%d`)
- `export.done` (format `%d`)

### Settings
- `settings.title`
- `settings.section.language`
- `settings.language.label`
- `settings.language.system`
- `settings.language.hint`
- `settings.section.appearance`
- `settings.appearance.dark`
- `settings.appearance.light`
- `settings.appearance.system`
- `settings.section.gestures`
- `settings.gesture.preset`
- `settings.gesture.macNative`
- `settings.gesture.macNative.desc`
- `settings.gesture.modeAdaptive`
- `settings.gesture.modeAdaptive.desc`
- `settings.gesture.classicWheel`
- `settings.gesture.classicWheel.desc`
- `settings.gesture.invertZoom`
- `settings.gesture.twoFingerRotate`
- `settings.section.favorites`
- `settings.favorites.empty`

### Common & Toasts
- `common.cancel`
- `common.done`
- `common.close`
- `common.undo`
- `common.copy`
- `common.copied`
- `toast.movedToTrash` (format `%d`)
- `toast.movedToFolder` (format `%d`, `%@`)
- `toast.copiedToFolder` (format `%d`, `%@`)
- `toast.undone`
- `toast.boardSaved`
- `toast.boardLoaded`
- `toast.savedCopy` (format `%@`)
- `toast.sentToCanvas` (format `%d`)
- `toast.archiveReadOnly`
- `toast.errorGeneric` (format `%@`)
- `toast.sessionRestored`

### v1.1.0 Shortcuts, Help Guide, Updates, Batch Review & Quick Peek

#### Shortcut Categories & Actions (33 keys)
- `shortcut.category.navigation`
- `shortcut.category.browserReview`
- `shortcut.category.canvas`
- `shortcut.category.viewTools`
- `shortcut.category.fileWindow`
- `shortcut.action.modeBrowser`
- `shortcut.action.modeCanvas`
- `shortcut.action.modeCompare`
- `shortcut.action.prevImage`
- `shortcut.action.nextImage`
- `shortcut.action.toggleBrowserFullPreview`
- `shortcut.action.markApproved`
- `shortcut.action.markMaybe`
- `shortcut.action.markRejected`
- `shortcut.action.rate0`
- `shortcut.action.rate1`
- `shortcut.action.rate2`
- `shortcut.action.rate3`
- `shortcut.action.rate4`
- `shortcut.action.rate5`
- `shortcut.action.moveToTrash`
- `shortcut.action.sendToCanvas`
- `shortcut.action.compareSelected`
- `shortcut.action.canvasFitScene`
- `shortcut.action.canvasGridArrange`
- `shortcut.action.canvasNormalizeSize`
- `shortcut.action.canvasRemoveSelected`
- `shortcut.action.canvasQuickPeek`
- `shortcut.action.toggleInspector`
- `shortcut.action.toggleGrayscale`
- `shortcut.action.toggleColorPicker`
- `shortcut.action.toggleAlwaysOnTop`
- `shortcut.action.showHelpGuide`
- `shortcut.action.newWindow`
- `shortcut.action.checkForUpdates`

#### Settings Tabs, Shortcuts Editor & Workflow Preferences
- `settings.tab.general`
- `settings.tab.gestures`
- `settings.tab.shortcuts`
- `settings.tab.updates`
- `settings.shortcuts.hint`
- `settings.shortcuts.recording`
- `settings.shortcuts.clickToRecord`
- `settings.shortcuts.resetOne`
- `settings.shortcuts.resetAll`
- `settings.shortcuts.conflict` (format `%@`)
- `settings.gesture.twoFingerDoubleTapRemove`
- `settings.gesture.twoFingerDoubleTapRemove.desc`
- `settings.section.workflow`
- `settings.workflow.autoAdvance`
- `settings.workflow.autoAdvance.desc`
- `settings.workflow.restoreSession`
- `settings.workflow.restoreSession.desc`
- `settings.section.updates`
- `settings.updates.autoCheck`
- `settings.updates.autoDownload`
- `settings.updates.currentVersion` (format `%@`)
- `settings.updates.checkNow`

#### GitHub Releases Updater & About
- `update.title`
- `update.repoLabel`
- `update.checkNow`
- `update.checking`
- `update.upToDate` (format `%@`)
- `update.available` (format `%@`)
- `update.releaseNotes`
- `update.download`
- `update.downloading` (format `%d`)
- `update.cancelDownload`
- `update.readyToInstall`
- `update.sha256Verified`
- `update.sha256Unverified`
- `update.installAndRelaunch`
- `update.installing`
- `update.revealInFinder`
- `update.openGitHub`
- `update.failed` (format `%@`)
- `update.badge.new` (format `%@`)

#### Help & Trackpad Gestures Guide
- `help.title`
- `help.subtitle`
- `help.tab.trackpad`
- `help.tab.shortcuts`
- `help.tab.workflow`
- `help.trackpad.pan.title`
- `help.trackpad.pan.desc`
- `help.trackpad.zoom.title`
- `help.trackpad.zoom.desc`
- `help.trackpad.swipe.title`
- `help.trackpad.swipe.desc`
- `help.trackpad.rotate.title`
- `help.trackpad.rotate.desc`
- `help.trackpad.doubleTapRemove.title`
- `help.trackpad.doubleTapRemove.desc`
- `help.trackpad.quickPeek.title`
- `help.trackpad.quickPeek.desc`
- `help.workflow.review.title`
- `help.workflow.review.desc`
- `help.workflow.canvas.title`
- `help.workflow.canvas.desc`
- `help.workflow.compare.title`
- `help.workflow.compare.desc`
- `help.workflow.archive.title`
- `help.workflow.archive.desc`

#### Menus, Toolbar, Batch Review & Canvas Quick Peek
- `menu.file.newWindow`
- `menu.help.guide`
- `menu.help.checkUpdates`
- `menu.help.about`
- `toolbar.help`
- `toolbar.updates`
- `browser.batch.trashRejected` (format `%d`)
- `browser.batch.moveApproved` (format `%d`)
- `browser.batch.confirmTrashRejectedTitle`
- `browser.batch.confirmTrashRejectedMessage` (format `%d`)
- `canvas.quickPeek.hint`
- `canvas.quickPeek.close`
- `canvas.removedFromCanvas` (format `%d`)
- `canvas.toolbar.quickPeek`

### v1.2.0 Browser Layouts, Multi-Selection, Canvas Dock, Recent Containers & Canvas Clear
- `browser.layout.label`
- `browser.layout.justified`
- `browser.layout.uniformGrid`
- `browser.layout.masonry`
- `browser.selection.count` (format `%d`)
- `browser.selection.selectAll`
- `browser.selection.clear`
- `browser.dock.title`
- `browser.dock.dropHint`
- `browser.dock.count` (format `%d`)
- `browser.dock.openCanvas`
- `browser.dock.toggle`
- `browser.dock.clear`
- `browser.recent.title`
- `browser.recent.empty`
- `browser.recent.clear`
- `canvas.toolbar.addFolder`
- `canvas.toolbar.clearCanvas`
- `canvas.menu.addFolder`
- `canvas.menu.clearCanvas`
- `canvas.cleared` (format `%d`)
- `inspector.canvasSelectionHint`

### v1.3.0 Studio Sound Effects, Animations & Rotation Snap
- `settings.section.feedback`
- `settings.feedback.soundEffects`
- `settings.feedback.soundEffects.desc`
- `settings.feedback.soundVolume`
- `settings.feedback.soundPreview`
- `settings.feedback.animations`
- `settings.feedback.animations.desc`
- `settings.gesture.twoFingerRotate.desc`
- `canvas.snap.angle` (format `%d`)

### v1.4.0 Default macOS Viewer & Async Loading States
- `settings.section.defaultViewer`
- `settings.defaultViewer.statusDefault`
- `settings.defaultViewer.statusNotDefault`
- `settings.defaultViewer.setAsDefault`
- `settings.defaultViewer.restorePreview`
- `settings.defaultViewer.desc`
- `toast.defaultViewerSet` (format `%d`, `%d`)
- `toast.defaultViewerRestored`
- `toast.unsupportedFiles`
- `browser.loading`
- `canvas.importing`
- `canvas.importingCount` (format `%d`)

### v1.5.0 Canvas Pure Fullscreen, Color Filter "None", Recursive Folder Guard & Streaming Progress
- `shortcut.action.toggleCanvasPureFullscreen`
- `canvas.toolbar.pureFullscreen`
- `canvas.pureFullscreen.exit`
- `canvas.pureFullscreen.hint`
- `filter.color.all`
- `filter.color.none`
- `filter.color.red`
- `filter.color.orange`
- `filter.color.yellow`
- `filter.color.green`
- `filter.color.blue`
- `filter.color.purple`
- `folderGuard.title`
- `folderGuard.browserMessage` (format `%d`, `%d`, `%@`)
- `folderGuard.canvasMessage` (format `%d`, `%d`, `%@`)
- `folderGuard.loadAll` (format `%d`)
- `folderGuard.topLevelOnly` (format `%d`)
- `folderGuard.loadCapped` (format `%d`)
- `browser.streamingProgress` (format `%d`, `%d`)

### v1.6.0 Instant Lightbox Preview Mode
- `settings.section.preview`
- `settings.preview.openInPreviewMode`
- `settings.preview.openInPreviewMode.desc`
- `settings.preview.autoResizeOnNavigate`
- `settings.preview.autoResizeOnNavigate.desc`
- `preview.enter`
- `preview.exit`
- `preview.openWorkspace`
- `preview.toggleFilmstrip`
- `preview.toggleInfo`
- `preview.zoomFit`
- `preview.zoomActual`
- `preview.rotateLeft`
- `preview.rotateRight`
- `preview.sendToCanvas`
- `preview.prevImage`
- `preview.nextImage`
- `preview.counter` (format `%d`, `%d`)
- `preview.hint.escClose`
- `preview.hint.escBack`

### v1.7.0 Native Retouch Studio & Signature Overlay (50 keys)
- Models (`RetouchModels.swift`): `RetouchStrength`, `ColorAdjustments`, `SignatureTintMode`, `SignatureOverlaySettings`, `RetouchRecipe`, `RetouchPreset`
- Services (`RetouchEngine.swift`): `RetouchEngine` (Metal compute pipeline + CPU fallback + signature trim/composite), `RetouchPresetStore` (`retouch_state.json`)
- Extended `BatchExportOptions` with optional `retouchRecipe: RetouchRecipe? = nil`; added `ImageEditService.saveRetouchedCopy(...)` and `AppStore.openRetouchSheet(for:)`, `AppStore.openBatchExportSheet(applyRetouch:)`, `AppStore.saveRetouchedCopy(of:recipe:to:)`
- UI (`RetouchStudioSheet.swift`): 8-slider panel, built-in/custom presets, strength switcher, interactive Before/After split curtain, draggable/resizable signature overlay, single save & batch export handoff
- Keys: `toolbar.retouch`, `menu.file.retouchStudio`, `inspector.edit.retouchStudio`, `browser.context.retouchStudio`, `export.retouch.*` (3), `retouch.*` (43)

### v1.8.0 Native Core ML Magic Eraser (26 keys)
- Models (`RetouchModels.swift`): `EraserStroke` (normalized `[0...1]` strokes + `brushWidthRatio` + `isRemoveMask`)
- Services (`MagicEraserEngine.swift`): `MagicEraserError`, `MagicEraserModelStatus`, `MagicEraserCatalog` (Apache-2.0 `LaMa.mlpackage` with dual HF / HF-Mirror URLs & SHA-256), `MagicEraserEngine` (mask rasterization, context-padded crop-and-stitch, feathered alpha-safe Core ML inpainting), `MagicEraserModelManager` (on-demand download, SHA-256 verification, compile cache, custom `.mlpackage`/`.mlmodelc` import)
- UI (`RetouchStudioSheet.swift`): `Tone & Signature` / `Magic Eraser` tool switcher, `MagicEraserBrushOverlay` (AppKit left-drag paint, right-drag unpaint, live cursor ring), model manager card, stroke & erase history stacks, `Save Erased Copy Only...`
- Keys: `retouch.mode.*` (2), `retouch.eraser.*` (24)

### v1.8.1 Comprehensive Localized Tooltips (104 keys)
- Added `tip.*` localized tooltips across all 10 locales covering main toolbar, browser dock & filters, preview lightbox, inspector, canvas HUD, compare mode, retouch studio, magic eraser, settings, and shortcut recorder.

### v1.9.0 200ms Native Tooltips, Resizable Zoomable Retouch Window, Magic Eraser Audit Fixes & Smart Double-Click (8 new keys, 604 total)
- UI (`StudioTooltip.swift`): `StudioTooltipManager` (`defaultDelaySeconds = 0.20` nonisolated, `.nonactivatingPanel` at `.statusBar` level, 60ms handoff, automatic edge clamping, `parseTooltipText(_:)` shortcut pill parser, click/scroll/key instant dismiss) and `.studioTooltip(_:)` ViewModifier replacing all 74 `.help(...)` calls.
- Canvas (`RetouchStageNSView.swift`): Unified flipped AppKit stage (`RetouchStageViewRepresentable` / `RetouchStageNSView`) with 25%–800% cursor-anchored zoom, Space+drag / middle-drag / two-finger pan, zoom-compatible Before/After split curtain, zoom-compatible signature drag & corner resize, and offscreen-rasterized uniform-alpha green eraser mask overlay with reliable left-paint / right-unpaint.
- UI (`RetouchStudioSheet.swift`): `RetouchStudioWindowController` independent resizable macOS `NSWindow` (min `900×580`, default `1240×800`, fullscreen support, `setFrameAutosaveName("LoopViewRetouchStudioWindow")`), floating zoom bar, full-res `erasedFullResRedoStack`, window-scoped shortcuts (`⌘Z`, `⌘⇧Z`, `[`/`]`, `⌘+`/`⌘-`, `⌘0`, `⌘1`, `Esc`), and non-blocking async save via `AppStore.saveRetouchedCGImageAsync` / `saveRetouchedCopyAsync`.
- Services (`MagicEraserEngine.swift`): Strict `CGColorSpace.sRGB` tagging + ColorSync conversion back to base color space (fixes Display P3 reddish patch), aspect-preserving edge-clamp square padding into 800×800 (fixes non-square distortion), separable 1D O(N) local-bbox feathering, and resilient `MagicEraserModelManager` (`ensureCompiledModelURL()`, non-interrupting `refreshStatus()`, auto-rebuild of broken `.mlmodelc`).
- Canvas (`SingleImageNSView.swift`): `DoubleClickPreviewAction` + `resolveDoubleClickAction(isPreviewLightbox:isZoomedIn:)` smart double-click routing (Browser split preview → Quick Preview; Quick Preview when fitted → Full Studio Workspace; zoomed in → Fit).
- Keys (`+8`, total `604`): `retouch.zoom.*` (3), `retouch.eraser.redoErase`, `tip.retouch.zoomIn`, `tip.retouch.zoomOut`, `tip.retouch.zoomFit`, `tip.retouch.zoom100`, `tip.retouch.eraser.redoErase` (plus updated `tip.preview.zoomActual`).

### v1.9.1 Precision Tooltip Anchoring, 4-Layer Zero-NSBeep, Zoom-Independent Brush & Masonry Preview-Return Hardening
- UI (`StudioTooltip.swift`): Replaced `NSHostingView` with pure AppKit `StudioTooltipBubbleNSView` + `panel.invalidateShadow()`, added `StudioTooltipManager.computePanelFrame(...)`, live `visibleRect` + pointer verification at presentation time, `NSView`/`CALayer` visibility walk, and `@Environment(\.studioTooltipsEnabled)` gating.
- Zero-NSBeep (`MainWindowView.swift`, `RetouchStudioSheet.swift`, `RetouchStageNSView.swift`, `ShortcutRecorderView.swift`, `StudioTheme.swift`, `BrowserView.swift`, `SettingsView.swift`, `EditAndExportSheets.swift`): 4-layer defense (`.focusable(false)` on sliders/icon buttons, `RetouchStudioWindow` `noResponder(for:)` override, `RetouchStageNSView` bare-key swallow, window/sheet `.keyDown`/`.keyUp` monitors with `KeyCaptureNSView.isCapturing` guard).
- Canvas (`RetouchStageNSView.swift`): `computeBrushWidthRatio(brushSizePoints:drawnImageWidth:)` keeps screen brush diameter constant while making image strokes proportionally finer on zoom; resets zoom/pan on `itemID` change; 2048px sharp live mask overlay.
- Grid (`MainWindowView.swift`, `BrowserGridViews.swift`): Outer-`ZStack` `PreviewModeView` overlay (zero hidden workspace resize); Masonry uses deterministic `VStack` columns (≤400) or `NSClipView`-culled `ZStack` (>400) with `.transaction { $0.animation = nil }`.

### v2.0.0 Flagship Apple-Grade Viewer: Spring Physics, Preview Context Menu, Vision AI, Animated Playback, Slideshow, Flip, Loupe & Rename (47 new keys, 651 total)
- Physics (`AppleSpringViewportPhysics.swift`): `AppleSpring1D` analytical damped harmonic oscillator + `AppleSpringViewportPhysics` rubber-band zoom/pan damping & inertial velocity decay, unified across `SingleImageNSView`, `CompareViewportNSView`, and `RetouchStageNSView`.
- Vision AI (`VisionStudioService.swift`): Native Apple Neural Engine `extractSubject(from:)` (`VNGenerateForegroundInstanceMaskRequest` transparent PNG cutout) and `recognizeText(in:)` (`VNRecognizeTextRequest` `.accurate` multi-language OCR) + alpha-preserving clipboard helper.
- Animation (`AnimatedImagePlayer.swift`, `PreviewModeView.swift`): `AnimatedImageDecoder` multi-frame GIF/APNG/WebP playback with 0% CPU sleep when inactive and decoupled `PreviewAnimationControlBar` (`LiveHUDState.animation*`).
- Format, Privacy & Rename (`ImageEditService.swift`, `AppStore.swift`, `EditAndExportSheets.swift`): One-click sibling `quickConvert` (PNG/JPEG/HEIC/TIFF with `_1` auto-dedupe), `stripMetadataCopy` (strips EXIF/GPS/TIFF/IPTC/MakerApple), `RenameItemSheet` (`renameItem`), `setAsDesktopWallpaper`, `openItem(_:withApplicationAt:)`, and `NSSharingServicePicker` AirDrop/Share in `SingleImageNSView.menu(for:)`.
- View Tools (`SingleImageNSView.swift`, `PreviewModeView.swift`, `MainWindowView.swift`): Preview Flip H/V (`H`/`V`), 2.0x–6.0x circular glass Loupe (`Z`, scroll adjusts magnification), Slideshow (`S`, `2s/3s/5s/8s`, shuffle), `Cmd+`/`Cmd-` spring zoom, and 0 compiler warnings.
