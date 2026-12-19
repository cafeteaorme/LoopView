import Combine
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import LoopViewCore

final class LoopViewV15Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("LoopViewV15Tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        tempRoot = base
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func makeTinyPNGData() -> Data {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil, width: 16, height: 16,
            bitsPerComponent: 8, bytesPerRow: 64,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )!
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.2, 0.7, 0.9, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let img = ctx.makeImage()!
        let mutable = NSMutableData()
        let dest = CGImageDestinationCreateWithData(mutable, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil)
        CGImageDestinationFinalize(dest)
        return mutable as Data
    }

    @MainActor
    private func makeIsolatedStore() -> (AppStore, UserDefaults, String) {
        let suite = "com.ayanamid.loopview.v15test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let l10n = L10n(initialLanguage: .en)
        let settingsStore = SettingsStore(userDefaults: defaults, storageKey: "s_v15", l10n: l10n)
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

    // MARK: - 1. Decoupled LiveHUDState & InspectorLiveState Zero-Cascade Guarantee

    @MainActor
    func testDecoupledLiveHUDAndInspectorStateZeroAppStoreCascade() {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        var appStoreEmits = 0
        var hudEmits = 0
        var inspectorEmits = 0
        var cancellables = Set<AnyCancellable>()

        store.objectWillChange.sink { _ in appStoreEmits += 1 }.store(in: &cancellables)
        store.hudState.objectWillChange.sink { _ in hudEmits += 1 }.store(in: &cancellables)
        store.inspectorState.objectWillChange.sink { _ in inspectorEmits += 1 }.store(in: &cancellables)

        store.canvasZoomPercent = 175
        store.compareZoomPercent = 220
        store.isCanvasImporting = true
        store.loadingMessage = "Importing..."
        store.toastMessage = "Saved"
        store.pickedColor = PickedColor(r: 42, g: 180, b: 255)
        store.activeMetadata = ImageMetadata(pixelWidth: 1920, pixelHeight: 1080)

        XCTAssertEqual(appStoreEmits, 0, "High-frequency HUD & Inspector mutations must NOT trigger AppStore.objectWillChange")
        XCTAssertGreaterThanOrEqual(hudEmits, 5)
        XCTAssertGreaterThanOrEqual(inspectorEmits, 2)
        XCTAssertEqual(store.hudState.canvasZoomPercent, 175)
        XCTAssertEqual(store.inspectorState.pickedColorHex, "#2AB4FF")
    }

    // MARK: - 2. Canvas Pure Fullscreen & Shortcut #29

    @MainActor
    func testCanvasPureFullscreenToggleAndAutoExitOnModeSwitch() {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertGreaterThanOrEqual(ShortcutAction.allCases.count, 29)
        XCTAssertTrue(ShortcutAction.allCases.contains(.toggleCanvasPureFullscreen))
        XCTAssertEqual(
            ShortcutAction.toggleCanvasPureFullscreen.defaultCombo,
            KeyCombo(key: "f", modifiers: [.command, .shift])
        )
        XCTAssertEqual(ShortcutAction.toggleCanvasPureFullscreen.scope, .canvas)

        store.workspaceMode = .canvas
        XCTAssertFalse(store.isCanvasPureFullscreen)
        store.toggleCanvasPureFullscreen()
        XCTAssertTrue(store.isCanvasPureFullscreen)

        // Switching away from Canvas automatically exits Pure Fullscreen
        store.workspaceMode = .browser
        XCTAssertFalse(store.isCanvasPureFullscreen)
    }

    // MARK: - 3. BrowserColorFilter .none (Untagged Only)

    @MainActor
    func testBrowserColorFilterNoneMatchesOnlyUntaggedItems() {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        let i1 = MediaItem(source: .file(tempRoot.appendingPathComponent("untagged.png")), review: ReviewMetadata(colorTag: .none))
        let i2 = MediaItem(source: .file(tempRoot.appendingPathComponent("red.png")), review: ReviewMetadata(colorTag: .red))
        let i3 = MediaItem(source: .file(tempRoot.appendingPathComponent("blue.png")), review: ReviewMetadata(colorTag: .blue))
        store.allItems = [i1, i2, i3]
        store.applyFilters()

        XCTAssertEqual(store.filterColor, .all)
        XCTAssertEqual(store.filteredItems.count, 3)

        store.filterColor = .none
        XCTAssertEqual(store.filteredItems.map(\.name), ["untagged.png"])

        store.filterColor = .red
        XCTAssertEqual(store.filteredItems.map(\.name), ["red.png"])

        store.resetFilters()
        XCTAssertEqual(store.filterColor, .all)
        XCTAssertEqual(store.filteredItems.count, 3)
    }

    // MARK: - 4. Recursive FolderScannerService (Skips Hidden & Packages) + Thresholds

    func testRecursiveFolderScannerSkipsPackagesAndDetectsThresholds() throws {
        let png = makeTinyPNGData()
        let root = tempRoot.appendingPathComponent("nested_root", isDirectory: true)
        let subA = root.appendingPathComponent("subA", isDirectory: true)
        let subDeep = subA.appendingPathComponent("deep", isDirectory: true)
        let fakeAppPkg = root.appendingPathComponent("FakeBundle.app/Contents/Resources", isDirectory: true)

        try FileManager.default.createDirectory(at: subDeep, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fakeAppPkg, withIntermediateDirectories: true)

        try png.write(to: root.appendingPathComponent("top_1.png"))
        try png.write(to: subA.appendingPathComponent("mid_2.png"))
        try png.write(to: subDeep.appendingPathComponent("deep_3.png"))
        try png.write(to: root.appendingPathComponent(".hidden.png"))
        try png.write(to: fakeAppPkg.appendingPathComponent("inside_package.png"))

        let summary = FolderScannerService.shared.scanFolder(at: root, targetMode: .browser)
        XCTAssertEqual(summary.topLevelImageCount, 1)
        XCTAssertEqual(summary.totalImageCount, 3, "Must include nested subdirs while skipping hidden files and .app packages")
        XCTAssertTrue(summary.hasSubdirectories)
        XCTAssertFalse(summary.exceedsThreshold)

        // Verify threshold math for Browser vs Canvas
        let largeCanvas = FolderScanSummary(
            rootURL: root, targetMode: .canvas,
            totalImageCount: 61, topLevelImageCount: 10, subdirectoryCount: 2, totalBytes: 1_000_000,
            recursiveEntries: [], topLevelEntries: []
        )
        XCTAssertTrue(largeCanvas.exceedsThreshold)

        let largeBrowser = FolderScanSummary(
            rootURL: root, targetMode: .browser,
            totalImageCount: 501, topLevelImageCount: 20, subdirectoryCount: 5, totalBytes: 1_000_000,
            recursiveEntries: [], topLevelEntries: []
        )
        XCTAssertTrue(largeBrowser.exceedsThreshold)
    }

    // MARK: - 5. Large Folder Guard Alert & Resolution Choices (.loadCapped / .cancel)

    @MainActor
    func testLargeFolderAlertResolutionInCanvasMode() async throws {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        let png = makeTinyPNGData()
        let bigDir = tempRoot.appendingPathComponent("big_canvas_dir", isDirectory: true)
        let subDir = bigDir.appendingPathComponent("extra", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        // 5 top-level + 60 nested = 65 images (exceeds Canvas threshold of 60!)
        for i in 1...5 {
            try png.write(to: bigDir.appendingPathComponent("top_\(i).png"))
        }
        for i in 1...60 {
            try png.write(to: subDir.appendingPathComponent("nested_\(i).png"))
        }

        store.workspaceMode = .canvas
        store.addURLsToCanvas([bigDir])

        for _ in 0..<60 where store.pendingLargeFolderAlert == nil {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertNotNil(store.pendingLargeFolderAlert, "65-image folder import to Canvas must trigger large-folder guard alert")
        XCTAssertEqual(store.pendingLargeFolderAlert?.totalImageCount, 65)
        XCTAssertEqual(store.pendingLargeFolderAlert?.topLevelImageCount, 5)

        // Resolve with .loadCapped(10)
        store.resolveLargeFolderAlert(.loadCapped(10))
        XCTAssertNil(store.pendingLargeFolderAlert)
        for _ in 0..<60 where store.board.items.count < 10 {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(store.board.items.count, 10)
    }
}
