import Combine
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import LoopViewCore

final class LoopViewV16Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("LoopViewV16Tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        tempRoot = base
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func writePNG(in dir: URL, named name: String, width: Int, height: Int) throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )!
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.18, 0.78, 0.96, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let img = ctx.makeImage()!
        let url = dir.appendingPathComponent(name)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    @MainActor
    private func makeIsolatedStore() -> (AppStore, UserDefaults, String) {
        let suite = "com.ayanamid.loopview.v16test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let l10n = L10n(initialLanguage: .en)
        let settingsStore = SettingsStore(userDefaults: defaults, storageKey: "s_v16", l10n: l10n)
        settingsStore.update { $0.enableSoundEffects = false }
        let store = AppStore(
            imageLoader: ImageLoaderService(archiveService: ArchiveService(), diskCacheDirectory: tempRoot.appendingPathComponent("c_\(UUID().uuidString)", isDirectory: true)),
            reviewStore: ReviewStore(storageURL: tempRoot.appendingPathComponent("r_\(UUID().uuidString).json")),
            boardStore: CanvasBoardStore(),
            l10n: l10n,
            settingsStore: settingsStore,
            sessionStore: SessionStore(directoryURL: tempRoot.appendingPathComponent("sess_\(UUID().uuidString)", isDirectory: true))
        )
        return (store, defaults, suite)
    }

    // MARK: - 1. Aspect-Ratio Fitted Window Size Math

    func testAspectFittedWindowSizeMath() {
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1040)
        let maxW = (screen.width * 0.84).rounded(.down)
        let maxH = (screen.height * 0.84).rounded(.down)
        let minW = (screen.width * 0.42).rounded(.up)
        let minH = (screen.height * 0.42).rounded(.up)

        // Landscape 16:9
        let land = AppStore.computeAspectFittedWindowSize(imageSize: CGSize(width: 3840, height: 2160), visibleFrame: screen)
        XCTAssertGreaterThan(land.width, land.height)
        XCTAssertLessThanOrEqual(land.width, maxW)
        XCTAssertLessThanOrEqual(land.height, maxH)
        XCTAssertTrue(land.width >= minW || land.height >= minH)
        XCTAssertEqual(land.width / land.height, 16.0 / 9.0, accuracy: 0.05)

        // Portrait 9:16
        let port = AppStore.computeAspectFittedWindowSize(imageSize: CGSize(width: 1080, height: 1920), visibleFrame: screen)
        XCTAssertGreaterThan(port.height, port.width)
        XCTAssertLessThanOrEqual(port.width, maxW)
        XCTAssertLessThanOrEqual(port.height, maxH)
        XCTAssertTrue(port.width >= minW || port.height >= minH)
        XCTAssertEqual(port.width / port.height, 9.0 / 16.0, accuracy: 0.05)

        // Square 1:1
        let sq = AppStore.computeAspectFittedWindowSize(imageSize: CGSize(width: 2000, height: 2000), visibleFrame: screen)
        XCTAssertEqual(sq.width, sq.height, accuracy: 4.0)
        XCTAssertLessThanOrEqual(sq.width, maxW)
        XCTAssertLessThanOrEqual(sq.height, maxH)
        XCTAssertTrue(sq.width >= minW || sq.height >= minH)

        // Tiny 64x64 scales up cleanly inside 42%-84% comfort window while respecting >= 420x320 floor
        let tiny = AppStore.computeAspectFittedWindowSize(imageSize: CGSize(width: 64, height: 64), visibleFrame: screen)
        XCTAssertGreaterThanOrEqual(tiny.width, 420)
        XCTAssertGreaterThanOrEqual(tiny.height, 320)
        XCTAssertLessThanOrEqual(tiny.width, maxW)
        XCTAssertLessThanOrEqual(tiny.height, maxH)
        XCTAssertEqual(tiny.width, tiny.height, accuracy: 4.0)

        // Ultra-wide panorama stays safely inside 84% ceiling and >= 320px height floor
        let pano = AppStore.computeAspectFittedWindowSize(imageSize: CGSize(width: 4000, height: 600), visibleFrame: screen)
        XCTAssertLessThanOrEqual(pano.width, maxW)
        XCTAssertLessThanOrEqual(pano.height, maxH)
        XCTAssertGreaterThanOrEqual(pano.width, 420)
        XCTAssertGreaterThanOrEqual(pano.height, 320)

        // Tall vertical comic strip stays safely inside 84% ceiling and >= 420px width floor
        let tall = AppStore.computeAspectFittedWindowSize(imageSize: CGSize(width: 600, height: 4000), visibleFrame: screen)
        XCTAssertLessThanOrEqual(tall.width, maxW)
        XCTAssertLessThanOrEqual(tall.height, maxH)
        XCTAssertGreaterThanOrEqual(tall.width, 420)
        XCTAssertGreaterThanOrEqual(tall.height, 320)

        // Zero / invalid image size falls back safely inside 42%-84% bounds
        let zero = AppStore.computeAspectFittedWindowSize(imageSize: .zero, visibleFrame: screen)
        XCTAssertGreaterThanOrEqual(zero.width, minW)
        XCTAssertGreaterThanOrEqual(zero.height, minH)
        XCTAssertLessThanOrEqual(zero.width, maxW)
        XCTAssertLessThanOrEqual(zero.height, maxH)
    }

    // MARK: - 2. v1.6.0 Settings Defaults & Backward Compatibility

    func testV16SettingsBackwardCompatAndDefaults() throws {
        let fresh = AppSettings()
        XCTAssertTrue(fresh.openImageFilesInPreviewMode)
        XCTAssertFalse(fresh.previewAutoResizeWindowOnNavigate)

        // Legacy v1.5.0 JSON without v1.6.0 keys
        let v15JSON = """
        {
          "language": "en",
          "appearance": "dark",
          "gesturePreset": "macNative",
          "invertZoom": false,
          "enableTwoFingerRotate": true,
          "alwaysOnTop": false,
          "showCanvasGrid": true,
          "compareSyncZoom": true,
          "thumbnailSize": 160,
          "favoriteFolders": [],
          "recentBoardPaths": [],
          "enableTwoFingerDoubleTapRemove": true,
          "autoAdvanceOnReview": false,
          "autoCheckUpdates": true,
          "autoDownloadUpdates": true,
          "restoreLastSession": true,
          "browserSplitRatio": 0.58,
          "browserLayoutMode": "justified",
          "showBrowserCanvasDock": true,
          "recentContainerPaths": [],
          "enableSoundEffects": true,
          "soundEffectsVolume": 0.65,
          "enableUIAnimations": true
        }
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(v15JSON.utf8))
        XCTAssertTrue(decoded.openImageFilesInPreviewMode)
        XCTAssertFalse(decoded.previewAutoResizeWindowOnNavigate)
    }

    // MARK: - 3. Preview Mode Lifecycle (Browser vs Finder Origin)

    @MainActor
    func testPreviewModeLifecycleBrowserVsFinderOrigin() throws {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        let u1 = try writePNG(in: tempRoot, named: "p1.png", width: 200, height: 120)
        let m1 = MediaItem(source: .file(u1))
        store.allItems = [m1]
        store.applyFilters()

        // Browser origin -> exit returns to Browser without closing window
        store.enterPreviewMode(for: m1, origin: .browserGrid)
        XCTAssertTrue(store.isPreviewMode)
        XCTAssertEqual(store.previewOrigin, .browserGrid)
        XCTAssertEqual(store.previewCloseWindowTrigger, 0)

        store.exitPreviewMode()
        XCTAssertFalse(store.isPreviewMode)
        XCTAssertEqual(store.previewCloseWindowTrigger, 0)

        // Finder origin -> exit requests window close, expand transitions to Browser workspace
        let beforeFit = store.previewAspectFitTrigger
        store.enterPreviewMode(for: m1, origin: .finderLaunch)
        XCTAssertTrue(store.isPreviewMode)
        XCTAssertEqual(store.previewOrigin, .finderLaunch)
        XCTAssertGreaterThan(store.previewAspectFitTrigger, beforeFit)

        store.showPreviewFilmstrip = true
        store.showPreviewInfoHUD = true
        store.expandPreviewToWorkspace()
        XCTAssertFalse(store.isPreviewMode)
        XCTAssertEqual(store.previewOrigin, .browserGrid)
        XCTAssertFalse(store.showPreviewFilmstrip)
        XCTAssertFalse(store.showPreviewInfoHUD)
        XCTAssertEqual(store.workspaceMode, .browser)

        // Re-enter from Finder and exit -> increments previewCloseWindowTrigger
        store.enterPreviewMode(for: m1, origin: .finderLaunch)
        store.exitPreviewMode()
        XCTAssertEqual(store.previewCloseWindowTrigger, 1)
    }

    // MARK: - 4. Finder Image Open -> Preview Mode, Review Flash & Send to Canvas Exit

    @MainActor
    func testFinderImageOpenRoutesToPreviewReviewFlashAndSendToCanvas() async throws {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        let dir = tempRoot.appendingPathComponent("finder_pics", isDirectory: true)
        let img1 = try writePNG(in: dir, named: "01_wide.png", width: 320, height: 180)
        let img2 = try writePNG(in: dir, named: "02_tall.png", width: 180, height: 320)

        store.openURLs([img1])
        XCTAssertTrue(store.isPreviewMode)
        XCTAssertEqual(store.previewOrigin, .finderLaunch)
        XCTAssertEqual(store.activeItem?.name, "01_wide.png")

        for _ in 0..<50 where store.isLoadingFolder || store.allItems.count < 2 {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(store.allItems.count, 2)
        XCTAssertEqual(img2.lastPathComponent, "02_tall.png")

        // Review status in Preview Mode triggers previewReviewFlash + autoAdvanceOnReview
        store.updateSettings { $0.autoAdvanceOnReview = true }
        store.setReviewStatus(.approved)
        XCTAssertNotNil(store.hudState.previewReviewFlash)
        XCTAssertEqual(store.hudState.previewReviewFlash?.labelKey, ReviewStatus.approved.localizationKey)
        XCTAssertEqual(store.activeItem?.name, "02_tall.png")

        // Rating in Preview Mode also triggers previewReviewFlash
        store.setRating(4)
        XCTAssertNotNil(store.hudState.previewReviewFlash)
        XCTAssertEqual(store.hudState.previewReviewFlash?.starCount, 4)

        // Send to Canvas cleanly exits Preview Mode and enters Canvas
        store.sendSelectedToCanvas()
        XCTAssertFalse(store.isPreviewMode)
        XCTAssertEqual(store.workspaceMode, .canvas)
    }

    // MARK: - 5. Preview Info HUD Refreshes Metadata Even When Main Inspector Is Hidden

    @MainActor
    func testPreviewInfoHUDRefreshesMetadataWhenMainInspectorHidden() async throws {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        let imgURL = try writePNG(in: tempRoot, named: "meta_test.png", width: 240, height: 160)
        let item = MediaItem(source: .file(imgURL))
        store.showInspector = false
        store.allItems = [item]
        store.applyFilters()
        store.selectItem(item, mode: .replace)

        store.enterPreviewMode(for: item, origin: .browserGrid)
        store.showPreviewInfoHUD = true

        for _ in 0..<50 where store.inspectorState.activeMetadata == nil {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(store.inspectorState.activeMetadata?.pixelWidth, 240)
        XCTAssertEqual(store.inspectorState.activeMetadata?.pixelHeight, 160)
    }
}
