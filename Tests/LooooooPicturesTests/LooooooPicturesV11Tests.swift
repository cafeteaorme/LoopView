import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import LooooooPicturesCore

final class LooooooPicturesV11Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("LooooooPicturesV11Tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        tempRoot = base
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func writeSamplePNG(named name: String, width: Int = 160, height: Int = 120) throws -> URL {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )!
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.15, 0.72, 0.94, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let img = ctx.makeImage()!
        let url = tempRoot.appendingPathComponent(name)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    // MARK: - 1. ShortcutManager: Defaults, Customization, Conflicts & Persistence

    @MainActor
    func testShortcutManagerCustomizationConflictsAndPersistence() throws {
        let suiteName = "com.ayanamid.loooooopictures.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertGreaterThanOrEqual(ShortcutAction.allCases.count, 28)
        for action in ShortcutAction.allCases {
            XCTAssertFalse(action.defaultCombo.displayString.isEmpty)
        }
        XCTAssertEqual(KeyCombo(key: "k", modifiers: [.command, .shift]).displayString, "⇧⌘K")
        XCTAssertEqual(KeyCombo(key: "space").displayString, "Space")
        XCTAssertEqual(KeyCombo(key: "backspace").displayString, "⌫")

        let manager1 = ShortcutManager(userDefaults: defaults, storageKey: "shortcuts_test")
        XCTAssertFalse(manager1.isCustomized(.markApproved))
        XCTAssertEqual(manager1.combo(for: .markApproved), KeyCombo(key: "p"))

        // Browser (.toggleBrowserFullPreview) and Canvas (.canvasQuickPeek) both default to Space without conflicting
        let spaceConflictsBrowser = manager1.conflicts(for: KeyCombo(key: "space"), excluding: .toggleBrowserFullPreview)
        XCTAssertTrue(spaceConflictsBrowser.isEmpty, "Browser and Canvas scopes must not conflict with each other")

        // Global action (.toggleInspector = 'i') conflicts with Browser action if assigned 'i'
        let inspectorConflicts = manager1.conflicts(for: KeyCombo(key: "i"), excluding: .markApproved)
        XCTAssertTrue(inspectorConflicts.contains(.toggleInspector))

        // Customize & verify persistence across instances
        let customCombo = KeyCombo(key: "a", modifiers: [.command, .shift])
        manager1.setCombo(customCombo, for: .markApproved)
        XCTAssertTrue(manager1.isCustomized(.markApproved))
        XCTAssertEqual(manager1.matchAction(for: customCombo, allowedActions: [.markApproved, .markRejected]), .markApproved)

        let manager2 = ShortcutManager(userDefaults: defaults, storageKey: "shortcuts_test")
        XCTAssertEqual(manager2.combo(for: .markApproved), customCombo)
        XCTAssertTrue(manager2.isCustomized(.markApproved))

        // Reset single & reset all
        manager2.resetAction(.markApproved)
        XCTAssertFalse(manager2.isCustomized(.markApproved))
        XCTAssertEqual(manager2.combo(for: .markApproved), KeyCombo(key: "p"))

        manager2.setCombo(KeyCombo(key: "z", modifiers: [.option]), for: .toggleGrayscale)
        manager2.resetAll()
        XCTAssertTrue(manager2.overrides.isEmpty)
    }

    // MARK: - 2. UpdateService: Semver, Asset Selection & SHA256 Verification

    func testUpdateServiceSemverAssetSelectionAndSHA256() throws {
        // Canonical repo check
        XCTAssertEqual(UpdateService.repositoryOwner, "cafeteaorme")
        XCTAssertEqual(UpdateService.repositoryName, "LooooooPictures")
        XCTAssertEqual(UpdateService.expectedBundleIdentifier, "com.ayanamid.loooooopictures")

        // Semver comparisons
        XCTAssertTrue(UpdateService.isNewerVersion("1.2.0", than: "1.1.0"))
        XCTAssertTrue(UpdateService.isNewerVersion("v2.0.0", than: "1.9.9"))
        XCTAssertTrue(UpdateService.isNewerVersion("1.10.0", than: "1.2.0"))
        XCTAssertTrue(UpdateService.isNewerVersion("1.1.1", than: "1.1.0"))
        XCTAssertTrue(UpdateService.isNewerVersion("1.2.0", than: "1.2.0-beta.1"))
        XCTAssertTrue(UpdateService.isNewerVersion("1.2.0-beta.2", than: "1.2.0-beta.1"))
        XCTAssertFalse(UpdateService.isNewerVersion("1.1.0", than: "v1.1.0"))
        XCTAssertFalse(UpdateService.isNewerVersion("1.0.9", than: "1.1.0"))
        XCTAssertFalse(UpdateService.isNewerVersion("1.2.0-beta.1", than: "1.2.0"))

        // Asset selection prefers arm64.dmg + exact .sha256
        let assets = [
            ReleaseAsset(name: "LooooooPictures-1.2.0-x86_64.zip", browserDownloadURL: URL(string: "https://example.com/x64.zip")!),
            ReleaseAsset(name: "LooooooPictures-1.2.0-arm64.zip", browserDownloadURL: URL(string: "https://example.com/arm64.zip")!),
            ReleaseAsset(name: "LooooooPictures-1.2.0-arm64.dmg", browserDownloadURL: URL(string: "https://example.com/arm64.dmg")!),
            ReleaseAsset(name: "LooooooPictures-1.2.0-arm64.dmg.sha256", browserDownloadURL: URL(string: "https://example.com/arm64.dmg.sha256")!)
        ]
        let selected = UpdateService.selectBestAsset(from: assets)
        XCTAssertEqual(selected.download?.name, "LooooooPictures-1.2.0-arm64.dmg")
        XCTAssertEqual(selected.checksum?.name, "LooooooPictures-1.2.0-arm64.dmg.sha256")

        // SHA256 file hash + shasum text parsing
        let payloadFile = tempRoot.appendingPathComponent("LooooooPictures-1.2.0-arm64.dmg")
        try Data("LooooooPictures release payload bytes".utf8).write(to: payloadFile)
        let computed = try UpdateService.computeSHA256(of: payloadFile)
        XCTAssertEqual(computed.count, 64)

        let shaFileText = """
        0000000000000000000000000000000000000000000000000000000000000000  other-file.zip
        \(computed)  LooooooPictures-1.2.0-arm64.dmg
        """
        let parsed = UpdateService.parseSHA256(from: shaFileText, expectedFilename: "LooooooPictures-1.2.0-arm64.dmg")
        XCTAssertEqual(parsed, computed)
    }

    // MARK: - 3. SessionStore, Backward-Compatible AppSettings & Multi-Window Sync

    @MainActor
    func testSessionStoreAndBackwardCompatibleSettings() async throws {
        // v1.0.0 AppSettings JSON (missing all v1.1.0 keys) must decode cleanly with defaults
        let legacyJSON = """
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
          "recentBoardPaths": []
        }
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.language, .en)
        XCTAssertTrue(decoded.enableTwoFingerDoubleTapRemove)
        XCTAssertFalse(decoded.autoAdvanceOnReview)
        XCTAssertTrue(decoded.autoCheckUpdates)
        XCTAssertTrue(decoded.autoDownloadUpdates)
        XCTAssertTrue(decoded.restoreLastSession)
        XCTAssertEqual(decoded.browserSplitRatio, 0.58, accuracy: 0.001)

        // SessionStore round-trip
        let sessionDir = tempRoot.appendingPathComponent("session_store", isDirectory: true)
        let sessionStore = SessionStore(directoryURL: sessionDir)
        let snapshot = SessionSnapshot(
            lastContainerPath: "/tmp/photos",
            isArchiveContainer: false,
            lastSelectedFilename: "hero.jpg",
            workspaceMode: .canvas,
            browserSplitRatio: 0.99, // clamps to 0.80
            windowFrame: WindowFrameRect(x: 100, y: 120, width: 1400, height: 900),
            hasAutosavedCanvas: true
        )
        sessionStore.saveSession(snapshot)
        let reloaded = sessionStore.loadSession()
        XCTAssertEqual(reloaded?.lastContainerPath, "/tmp/photos")
        XCTAssertEqual(reloaded?.lastSelectedFilename, "hero.jpg")
        XCTAssertEqual(reloaded?.workspaceMode, .canvas)
        XCTAssertEqual(reloaded?.browserSplitRatio ?? 0, 0.80, accuracy: 0.001)
        XCTAssertEqual(reloaded?.windowFrame?.width, 1400)

        // Autosave board round-trip
        let sampleImg = try writeSamplePNG(named: "autosave_ref.png")
        let board = CanvasBoardDocument(
            name: "Autosave Draft",
            items: [CanvasItem(source: .file(sampleImg), x: 50, y: 60, width: 200, height: 150)]
        )
        sessionStore.saveAutosaveBoard(board)
        let reloadedBoard = sessionStore.loadAutosaveBoard()
        XCTAssertEqual(reloadedBoard?.name, "Autosave Draft")
        XCTAssertEqual(reloadedBoard?.items.count, 1)

        // Multi-window SettingsStore sync across two independent AppStore windows
        let suite = "com.ayanamid.loooooopictures.settings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let sharedSettings = SettingsStore(userDefaults: defaults, storageKey: "settings_sync", l10n: L10n(initialLanguage: .en))
        let win1 = AppStore(settingsStore: sharedSettings, sessionStore: sessionStore, isPrimaryWindow: true)
        let win2 = AppStore(settingsStore: sharedSettings, sessionStore: sessionStore, isPrimaryWindow: false)

        win1.updateSettings { $0.autoAdvanceOnReview = true }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(win2.settings.autoAdvanceOnReview, "Settings update in window 1 must sync to window 2")
    }

    // MARK: - 4. Disk Thumbnail Cache & Prefetch

    func testDiskThumbnailCacheAndPrefetch() async throws {
        let cacheDir = tempRoot.appendingPathComponent("thumb_cache", isDirectory: true)
        let img1 = try writeSamplePNG(named: "cache_1.png", width: 240, height: 180)
        let img2 = try writeSamplePNG(named: "cache_2.png", width: 240, height: 180)

        let loader = ImageLoaderService(archiveService: ArchiveService(), diskCacheDirectory: cacheDir)
        let firstLoad = await loader.loadThumbnail(for: .file(img1), maxPixelSize: 128)
        XCTAssertNotNil(firstLoad)

        // Allow async utility disk write to settle
        try await Task.sleep(nanoseconds: 250_000_000)
        let cachedFiles = (try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil)) ?? []
        XCTAssertGreaterThanOrEqual(cachedFiles.count, 1, "Thumbnail should be written to disk cache")

        // Clear memory cache and confirm reload succeeds cleanly from disk cache
        loader.clearMemoryCaches()
        let reloaded = await loader.loadThumbnail(for: .file(img1), maxPixelSize: 128)
        XCTAssertNotNil(reloaded)

        // Neighbor prefetch runs cleanly
        let items = [MediaItem(source: .file(img1)), MediaItem(source: .file(img2))]
        loader.prefetchAround(index: 0, in: items, radius: 2)
        try await Task.sleep(nanoseconds: 200_000_000)
    }

    // MARK: - 5. AppStore Batch Review, Auto-Advance, Canvas Undo Toast & Quick Peek

    @MainActor
    func testAppStoreBatchReviewCanvasUndoAndQuickPeek() async throws {
        let img1 = try writeSamplePNG(named: "shot_01.png")
        let img2 = try writeSamplePNG(named: "shot_02.png")
        let sessionStore = SessionStore(directoryURL: tempRoot.appendingPathComponent("sess2", isDirectory: true))
        let reviewStore = ReviewStore(storageURL: tempRoot.appendingPathComponent("rev2.json"))
        let suite = "com.ayanamid.loooooopictures.appstore.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settingsStore = SettingsStore(userDefaults: defaults, storageKey: "s2", l10n: L10n(initialLanguage: .en))
        let store = AppStore(
            reviewStore: reviewStore,
            boardStore: CanvasBoardStore(),
            l10n: L10n(initialLanguage: .en),
            settingsStore: settingsStore,
            sessionStore: sessionStore
        )

        let m1 = MediaItem(source: .file(img1))
        let m2 = MediaItem(source: .file(img2))
        store.allItems = [m1, m2]
        store.filteredItems = [m1, m2]
        store.selectItem(m1, extending: false)

        // Enable autoAdvanceOnReview and approve active selection (m1) -> should auto-advance activeItemID to m2
        store.updateSettings { $0.autoAdvanceOnReview = true }
        store.setReviewStatus(.approved)
        XCTAssertEqual(store.approvedCount, 1)
        XCTAssertEqual(store.activeItemID, m2.id)

        // Move all approved into a destination directory
        let approvedDir = tempRoot.appendingPathComponent("approved_export", isDirectory: true)
        store.moveAllApproved(to: approvedDir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: approvedDir.appendingPathComponent("shot_01.png").path))

        // Canvas item removal with clickable Undo toast
        let cItem = CanvasItem(source: .file(img2), x: 100, y: 100, width: 200, height: 150)
        store.board = CanvasBoardDocument(name: "Test", items: [cItem])
        store.selectedCanvasItemIDs = [cItem.id]

        // Quick Peek toggle
        store.toggleCanvasQuickPeek()
        XCTAssertEqual(store.canvasQuickPeekItemID, cItem.id)
        store.toggleCanvasQuickPeek()
        XCTAssertNil(store.canvasQuickPeekItemID)

        // Remove & Undo via toast action
        store.removeCanvasItems(ids: [cItem.id])
        XCTAssertTrue(store.board.items.isEmpty)
        XCTAssertTrue(store.toastCanUndo)
        XCTAssertNotNil(store.toastUndoAction)

        store.performToastUndo()
        XCTAssertEqual(store.board.items.count, 1)
        XCTAssertEqual(store.board.items.first?.id, cItem.id)
    }
}
