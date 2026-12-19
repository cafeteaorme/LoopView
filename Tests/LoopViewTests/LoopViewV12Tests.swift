import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import LoopViewCore

final class LoopViewV12Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("LoopViewV12Tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        tempRoot = base
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func writeJPEG(in dir: URL, named name: String, width: Int, height: Int, orientation: Int = 1) throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )!
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.2, 0.75, 0.95, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let img = ctx.makeImage()!

        let url = dir.appendingPathComponent(name)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        let props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.9,
            kCGImagePropertyOrientation: orientation
        ]
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    @MainActor
    private func makeIsolatedStore() -> (AppStore, UserDefaults, String) {
        let suite = "com.ayanamid.loopview.v12test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let l10n = L10n(initialLanguage: .en)
        let settingsStore = SettingsStore(userDefaults: defaults, storageKey: "s_v12", l10n: l10n)
        let reviewStore = ReviewStore(storageURL: tempRoot.appendingPathComponent("rev_\(UUID().uuidString).json"))
        let sessionStore = SessionStore(directoryURL: tempRoot.appendingPathComponent("sess_\(UUID().uuidString)", isDirectory: true))
        let loader = ImageLoaderService(archiveService: ArchiveService(), diskCacheDirectory: tempRoot.appendingPathComponent("cache_\(UUID().uuidString)", isDirectory: true))
        let store = AppStore(
            imageLoader: loader,
            archiveService: ArchiveService(),
            reviewStore: reviewStore,
            boardStore: CanvasBoardStore(),
            l10n: l10n,
            settingsStore: settingsStore,
            sessionStore: sessionStore
        )
        return (store, defaults, suite)
    }

    // MARK: - 1. BrowserLayoutMode & Backward-Compatible Settings

    func testBrowserLayoutModeAndBackwardCompatibleSettings() throws {
        XCTAssertEqual(BrowserLayoutMode.allCases, [.justified, .uniformGrid, .masonry])
        for mode in BrowserLayoutMode.allCases {
            XCTAssertFalse(mode.sfSymbolName.isEmpty)
            XCTAssertTrue(mode.localizationKey.hasPrefix("browser.layout."))
        }

        // Legacy v1.1.0 JSON missing v1.2.0 keys
        let v11JSON = """
        {
          "language": "en",
          "appearance": "dark",
          "gesturePreset": "macNative",
          "invertZoom": false,
          "enableTwoFingerRotate": false,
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
          "browserSplitRatio": 0.58
        }
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(v11JSON.utf8))
        XCTAssertEqual(decoded.browserLayoutMode, .justified)
        XCTAssertTrue(decoded.showBrowserCanvasDock)
        XCTAssertTrue(decoded.recentContainerPaths.isEmpty)
    }

    // MARK: - 2. Header-Only probePixelSize (with EXIF Orientation Swap)

    func testProbePixelSizeWithEXIFOrientation() throws {
        let normalURL = try writeJPEG(in: tempRoot, named: "normal_16x9.jpg", width: 320, height: 180, orientation: 1)
        let rotatedURL = try writeJPEG(in: tempRoot, named: "rotated_9x16.jpg", width: 320, height: 180, orientation: 6)

        let loader = ImageLoaderService(archiveService: ArchiveService(), diskCacheDirectory: tempRoot.appendingPathComponent("c_probe", isDirectory: true))
        let normalSize = loader.probePixelSize(for: .file(normalURL))
        let rotatedSize = loader.probePixelSize(for: .file(rotatedURL))

        XCTAssertEqual(normalSize, CGSize(width: 320, height: 180))
        XCTAssertEqual(rotatedSize, CGSize(width: 180, height: 320), "EXIF orientation 6 must swap width/height")
    }

    // MARK: - 3. Multi-Selection (Range, Toggle, Marquee) & Hidden Selection Pruning

    @MainActor
    func testBrowserMultiSelectionRangeToggleMarqueeAndFilterPruning() throws {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        let urls = try (1...5).map { idx in
            try writeJPEG(in: tempRoot, named: "img_0\(idx).jpg", width: 200, height: 150)
        }
        let items = urls.map { MediaItem(source: .file($0)) }
        store.allItems = items
        store.applyFilters()

        // Replace selection -> sets anchor
        store.selectItem(items[1], mode: .replace)
        XCTAssertEqual(store.selectedItemIDs, [items[1].id])
        XCTAssertEqual(store.selectionAnchorID, items[1].id)

        // Shift-range to index 3 -> selects indices 1, 2, 3
        store.selectItem(items[3], mode: .range)
        XCTAssertEqual(store.selectedItemIDs, Set([items[1].id, items[2].id, items[3].id]))
        XCTAssertEqual(store.activeItemID, items[3].id)

        // Cmd-toggle index 2 off -> leaves 1 and 3
        store.selectItem(items[2], mode: .toggle)
        XCTAssertEqual(store.selectedItemIDs, Set([items[1].id, items[3].id]))

        // Marquee selection -> replaces with arbitrary set
        store.setSelection(Set([items[0].id, items[4].id]), activeID: items[4].id)
        XCTAssertEqual(store.selectedItemIDs, Set([items[0].id, items[4].id]))
        XCTAssertEqual(store.activeItemID, items[4].id)

        // Filter to only img_01 -> must prune hidden img_05 from selectedItemIDs!
        store.searchQuery = "img_01"
        XCTAssertEqual(store.filteredItems.count, 1)
        XCTAssertEqual(store.selectedItemIDs, [items[0].id])
    }

    // MARK: - 4. OpenFolder Probes Sizes, Resets Stale Compare Slots & Tracks Recents

    @MainActor
    func testOpenFolderProbesSizesResetsCompareAndTracksRecents() async throws {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        let dirA = tempRoot.appendingPathComponent("folder_A", isDirectory: true)
        let dirB = tempRoot.appendingPathComponent("folder_B", isDirectory: true)
        _ = try writeJPEG(in: dirA, named: "a1.jpg", width: 400, height: 200)
        _ = try writeJPEG(in: dirA, named: "a2.jpg", width: 200, height: 300)
        _ = try writeJPEG(in: dirB, named: "b1.jpg", width: 300, height: 300)
        _ = try writeJPEG(in: dirB, named: "b2.jpg", width: 500, height: 250)

        store.openFolder(dirA, switchMode: true)
        for _ in 0..<40 where store.isLoadingFolder || store.allItems.isEmpty {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(store.allItems.count, 2)
        XCTAssertEqual(store.allItems.first(where: { $0.name == "a1.jpg" })?.pixelSize, CGSize(width: 400, height: 200))
        XCTAssertEqual(store.allItems.first(where: { $0.name == "a2.jpg" })?.pixelSize, CGSize(width: 200, height: 300))
        XCTAssertEqual(store.compareLeftItem?.name, "a1.jpg")
        XCTAssertEqual(store.compareRightItem?.name, "a2.jpg")

        // Open different folder B -> compare slots must reset cleanly to B's items (zero stale A items!)
        store.openFolder(dirB, switchMode: true)
        for _ in 0..<40 where store.isLoadingFolder || store.allItems.first?.name != "b1.jpg" {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(store.compareLeftItem?.name, "b1.jpg")
        XCTAssertEqual(store.compareRightItem?.name, "b2.jpg")

        // Recent containers MRU order: [dirB, dirA]
        XCTAssertEqual(store.settings.recentContainerPaths.first, dirB.standardizedFileURL.path)
        XCTAssertTrue(store.settings.recentContainerPaths.contains(dirA.standardizedFileURL.path))
        store.removeRecentContainer(dirA.standardizedFileURL.path)
        XCTAssertFalse(store.settings.recentContainerPaths.contains(dirA.standardizedFileURL.path))
    }

    // MARK: - 5. Inspector Follows Canvas Selection & Review Sync

    @MainActor
    func testInspectorFollowsCanvasSelectionAndReviewSync() throws {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        let imgURL = try writeJPEG(in: tempRoot, named: "canvas_ref.jpg", width: 320, height: 240)
        let cItem = CanvasItem(
            source: .file(imgURL),
            displayName: "canvas_ref.jpg",
            x: 50, y: 50, width: 320, height: 240,
            naturalWidth: 320, naturalHeight: 240,
            zIndex: 5
        )
        store.workspaceMode = .canvas
        store.board = CanvasBoardDocument(name: "Inspector Test", items: [cItem])
        XCTAssertNil(store.inspectedMediaItem)

        store.selectedCanvasItemIDs = [cItem.id]
        XCTAssertEqual(store.inspectedMediaItem?.source, .file(imgURL))
        XCTAssertEqual(store.inspectedMediaItem?.pixelSize, CGSize(width: 320, height: 240))

        // Reviewing while in Canvas mode persists cleanly to ReviewStore
        store.setReviewStatus(.approved)
        store.setRating(4)
        let persisted = store.reviewStore.metadata(for: MediaSource.file(imgURL))
        XCTAssertEqual(persisted.status, .approved)
        XCTAssertEqual(persisted.rating, 4)
    }

    // MARK: - 6. Canvas Drop Dock Non-Disruptive Add & Undoable Clear Canvas

    @MainActor
    func testCanvasDropDockNonDisruptiveAddAndUndoableClearCanvas() async throws {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        let u1 = try writeJPEG(in: tempRoot, named: "dock_1.jpg", width: 200, height: 120)
        let u2 = try writeJPEG(in: tempRoot, named: "dock_2.jpg", width: 120, height: 200)
        let items = [MediaItem(source: .file(u1)), MediaItem(source: .file(u2))]

        store.workspaceMode = .browser
        store.addMediaItemsToCanvas(items, switchToCanvas: false, showFeedback: true)
        for _ in 0..<40 where store.board.items.count < 2 {
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        XCTAssertEqual(store.workspaceMode, .browser, "Dropping onto Canvas Dock must keep user in Browser mode")
        XCTAssertEqual(store.board.items.count, 2)
        XCTAssertNotNil(store.toastMessage)

        // Undoable clearCanvas
        store.clearCanvas()
        XCTAssertTrue(store.board.items.isEmpty)
        XCTAssertTrue(store.toastCanUndo)
        XCTAssertNotNil(store.toastUndoAction)

        store.performToastUndo()
        XCTAssertEqual(store.board.items.count, 2)
    }
}
