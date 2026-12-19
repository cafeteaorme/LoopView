import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import LoopViewCore

final class LoopViewV13Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("LoopViewV13Tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        tempRoot = base
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func writePNG(in dir: URL, named name: String, width: Int = 160, height: Int = 120) throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )!
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.22, 0.80, 0.94, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let img = ctx.makeImage()!
        let url = dir.appendingPathComponent(name)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    // MARK: - 1. v1.3.0 Settings Defaults, Backward Compat & One-Time Two-Finger Rotate Migration

    @MainActor
    func testV13SettingsDefaultsAndOneTimeRotateMigration() throws {
        let fresh = AppSettings()
        XCTAssertTrue(fresh.enableTwoFingerRotate)
        XCTAssertTrue(fresh.enableSoundEffects)
        XCTAssertEqual(fresh.soundEffectsVolume, 0.65, accuracy: 0.001)
        XCTAssertTrue(fresh.enableUIAnimations)

        let suite = "com.ayanamid.loopview.v13mig.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // Seed a legacy v1.2.0 persisted settings blob with enableTwoFingerRotate = false and no v1.3 keys
        let v12JSON = """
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
          "browserSplitRatio": 0.58,
          "browserLayoutMode": "justified",
          "showBrowserCanvasDock": true,
          "recentContainerPaths": []
        }
        """
        defaults.set(Data(v12JSON.utf8), forKey: "settings_v13")

        // First launch on v1.3.0: migrates enableTwoFingerRotate -> true once
        let store1 = SettingsStore(userDefaults: defaults, storageKey: "settings_v13", l10n: L10n(initialLanguage: .en))
        XCTAssertTrue(store1.settings.enableTwoFingerRotate)
        XCTAssertTrue(store1.settings.enableSoundEffects)
        XCTAssertEqual(store1.settings.soundEffectsVolume, 0.65, accuracy: 0.001)
        XCTAssertTrue(store1.settings.enableUIAnimations)
        XCTAssertTrue(defaults.bool(forKey: SettingsStore.twoFingerRotateMigrationKey))

        // User manually toggles two-finger rotate OFF and sets out-of-range volume
        store1.update {
            $0.enableTwoFingerRotate = false
            $0.soundEffectsVolume = 1.75
        }
        XCTAssertEqual(store1.settings.soundEffectsVolume, 1.0, accuracy: 0.001)

        // Second launch: migration flag already set, so manual OFF must be respected
        let store2 = SettingsStore(userDefaults: defaults, storageKey: "settings_v13", l10n: L10n(initialLanguage: .en))
        XCTAssertFalse(store2.settings.enableTwoFingerRotate)
    }

    // MARK: - 2. Procedural Studio Sound Engine (All 9 Effects Valid 44.1kHz PCM WAV)

    @MainActor
    func testSoundEffectServiceSynthesizesValidWAVForAll9Effects() throws {
        let service = SoundEffectService()
        XCTAssertEqual(StudioSoundEffect.allCases.count, 9)

        for effect in StudioSoundEffect.allCases {
            let wav = service.wavData(for: effect)
            XCTAssertGreaterThan(wav.count, 44, "WAV payload for \(effect.rawValue) should exceed 44-byte header")

            let riff = String(data: wav.subdata(in: 0..<4), encoding: .ascii)
            let wave = String(data: wav.subdata(in: 8..<12), encoding: .ascii)
            let fmt  = String(data: wav.subdata(in: 12..<16), encoding: .ascii)
            let dataTag = String(data: wav.subdata(in: 36..<40), encoding: .ascii)
            XCTAssertEqual(riff, "RIFF")
            XCTAssertEqual(wave, "WAVE")
            XCTAssertEqual(fmt, "fmt ")
            XCTAssertEqual(dataTag, "data")

            // Verify NSSound can parse the synthesized WAV cleanly
            XCTAssertNotNil(NSSound(data: wav), "NSSound failed to decode \(effect.rawValue)")

            // Verify caching returns exact same bytes
            XCTAssertEqual(service.wavData(for: effect), wav)
        }
    }

    // MARK: - 3. Rapid-Click Deduplication on addMediaItemsToCanvas

    @MainActor
    func testRapidClickDeduplicationOnAddMediaItemsToCanvas() async throws {
        let suite = "com.ayanamid.loopview.v13dedup.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let l10n = L10n(initialLanguage: .en)
        let settingsStore = SettingsStore(userDefaults: defaults, storageKey: "s_dedup", l10n: l10n)
        // Mute sound during test execution
        settingsStore.update { $0.enableSoundEffects = false }

        let store = AppStore(
            imageLoader: ImageLoaderService(archiveService: ArchiveService(), diskCacheDirectory: tempRoot.appendingPathComponent("c1", isDirectory: true)),
            reviewStore: ReviewStore(storageURL: tempRoot.appendingPathComponent("r1.json")),
            boardStore: CanvasBoardStore(),
            l10n: l10n,
            settingsStore: settingsStore,
            sessionStore: SessionStore(directoryURL: tempRoot.appendingPathComponent("sess1", isDirectory: true))
        )

        let u1 = try writePNG(in: tempRoot, named: "dup_1.png")
        let u2 = try writePNG(in: tempRoot, named: "dup_2.png")
        let batch = [MediaItem(source: .file(u1)), MediaItem(source: .file(u2))]

        // Rapid double-click within 300ms -> should add batch only ONCE
        store.addMediaItemsToCanvas(batch, switchToCanvas: false, showFeedback: false)
        store.addMediaItemsToCanvas(batch, switchToCanvas: false, showFeedback: false)

        for _ in 0..<40 where store.board.items.count < 2 {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(store.board.items.count, 2, "Duplicate rapid click within 300ms must be deduplicated")

        // After >350ms, intentional second add succeeds
        try await Task.sleep(nanoseconds: 350_000_000)
        store.addMediaItemsToCanvas(batch, switchToCanvas: false, showFeedback: false)
        for _ in 0..<40 where store.board.items.count < 4 {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(store.board.items.count, 4)
    }

    // MARK: - 4. Rapid Container Switching Drops Stale Folder Load

    @MainActor
    func testRapidContainerSwitchingDropsStaleFolderLoad() async throws {
        let suite = "com.ayanamid.loopview.v13cancel.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let l10n = L10n(initialLanguage: .en)
        let settingsStore = SettingsStore(userDefaults: defaults, storageKey: "s_cancel", l10n: l10n)
        let store = AppStore(
            imageLoader: ImageLoaderService(archiveService: ArchiveService(), diskCacheDirectory: tempRoot.appendingPathComponent("c2", isDirectory: true)),
            reviewStore: ReviewStore(storageURL: tempRoot.appendingPathComponent("r2.json")),
            boardStore: CanvasBoardStore(),
            l10n: l10n,
            settingsStore: settingsStore,
            sessionStore: SessionStore(directoryURL: tempRoot.appendingPathComponent("sess2", isDirectory: true))
        )

        let dirA = tempRoot.appendingPathComponent("dir_A", isDirectory: true)
        let dirB = tempRoot.appendingPathComponent("dir_B", isDirectory: true)
        for i in 1...6 {
            _ = try writePNG(in: dirA, named: "alpha_\(i).png")
        }
        _ = try writePNG(in: dirB, named: "beta_only.png")

        // Rapidly switch from dirA to dirB before dirA finishes loading
        store.openFolder(dirA, switchMode: true)
        store.openFolder(dirB, switchMode: true)

        for _ in 0..<60 where store.isLoadingFolder || store.allItems.isEmpty {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        // Extra settle window to ensure stale dirA task does not overwrite dirB
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertEqual(store.currentContainerURL?.standardizedFileURL.path, dirB.standardizedFileURL.path)
        XCTAssertEqual(store.allItems.count, 1)
        XCTAssertEqual(store.allItems.first?.name, "beta_only.png")
    }
}
