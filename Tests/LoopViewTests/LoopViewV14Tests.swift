import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import LoopViewCore

final class LoopViewV14Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("LoopViewV14Tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        tempRoot = base
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func writePNG(in dir: URL, named name: String, width: Int = 64, height: Int = 64) throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )!
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.9, 0.2, 0.3, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let img = ctx.makeImage()!
        let url = dir.appendingPathComponent(name)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    private func zipDirectory(_ dir: URL, to archiveURL: URL) throws {
        if FileManager.default.fileExists(atPath: archiveURL.path) {
            try FileManager.default.removeItem(at: archiveURL)
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        proc.currentDirectoryURL = dir
        proc.arguments = ["-q", "-r", archiveURL.path, "."]
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0)
    }

    // MARK: - 1. Expanded Image Support (V1) & DefaultViewerService

    @MainActor
    func testExpandedImageTypeSupportAndDefaultViewerService() throws {
        let supported = [
            "photo.jpg", "photo.jpeg", "photo.jpe", "photo.jfif",
            "art.png", "web.webp", "shot.heic", "hdr.exr", "lossless.jp2",
            "texture.tga", "favicon.ico", "app.icns", "raw.rw2", "raw.pef",
            "raw.srw", "vector.svg"
        ]
        for filename in supported {
            XCTAssertTrue(MediaItem.isSupportedImage(path: filename), "Expected \(filename) to be supported")
        }

        let excluded = ["doc.pdf", "print.eps", "notes.txt", "movie.mp4", "pack.zip", "board.looop"]
        for filename in excluded {
            XCTAssertFalse(MediaItem.isSupportedImage(path: filename), "Expected \(filename) to be excluded")
        }

        // DefaultViewerService inspects types cleanly without mutating user system defaults in test
        let types = DefaultViewerService.managedImageContentTypes
        XCTAssertTrue(types.contains(.jpeg))
        XCTAssertTrue(types.contains(.png))
        XCTAssertTrue(types.contains(.webP))
        XCTAssertTrue(types.contains(.heic))
        XCTAssertTrue(types.contains(.gif))
        XCTAssertTrue(types.contains(.tiff))
        XCTAssertTrue(types.contains(.bmp))
        XCTAssertTrue(types.contains(.rawImage))

        let service = DefaultViewerService()
        XCTAssertFalse(service.resolvedLoopViewAppURL().path.isEmpty)
    }

    // MARK: - 2. Alpha-Preserving Grayscale Conversion (L14)

    func testAlphaPreservingGrayscaleImage() throws {
        let w = 32, h = 32
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )!
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        // Left half opaque vivid red, right half stays fully transparent (alpha = 0)
        ctx.setFillColor(CGColor(colorSpace: cs, components: [1.0, 0.0, 0.0, 1.0])!)
        ctx.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
        let src = ctx.makeImage()!

        let loader = ImageLoaderService(archiveService: ArchiveService(), diskCacheDirectory: tempRoot.appendingPathComponent("c_gray", isDirectory: true))
        guard let gray = loader.makeGrayscaleImage(from: src) else {
            XCTFail("makeGrayscaleImage returned nil")
            return
        }

        XCTAssertEqual(gray.width, w)
        XCTAssertEqual(gray.height, h)

        let leftPixel = loader.sampleColor(in: gray, atPixelX: 4, y: 16)
        let rightPixel = loader.sampleColor(in: gray, atPixelX: 24, y: 16)

        XCTAssertEqual(leftPixel?.a, 255, "Opaque region must stay opaque")
        XCTAssertEqual(leftPixel?.r, leftPixel?.g, "Grayscale channels must match (R==G)")
        XCTAssertEqual(leftPixel?.g, leftPixel?.b, "Grayscale channels must match (G==B)")
        XCTAssertEqual(rightPixel?.a, 0, "Transparent region must preserve alpha=0 instead of turning black")
    }

    // MARK: - 3. ReviewStore Batch API & Non-Blocking Background Persistence (L3)

    func testReviewStoreBatchAPIAndDebouncedPersistence() throws {
        let jsonURL = tempRoot.appendingPathComponent("batch_reviews.json")
        let keys = Set((0..<50).map { "/tmp/batch/photo_\($0).jpg" })

        let store1 = ReviewStore(storageURL: jsonURL)
        _ = store1.setStatus(.approved, forIDs: keys)
        _ = store1.setRating(4, forIDs: keys)
        _ = store1.setColorTag(.green, forIDs: keys)
        store1.flushSync()

        let store2 = ReviewStore(storageURL: jsonURL)
        XCTAssertEqual(store2.allRecords().count, 50)
        let sample = store2.metadata(for: "/tmp/batch/photo_25.jpg")
        XCTAssertEqual(sample.status, .approved)
        XCTAssertEqual(sample.rating, 4)
        XCTAssertEqual(sample.colorTag, .green)
    }

    // MARK: - 4. ArchiveService Cache Auto-Invalidation on File Change

    func testArchiveServiceAutoInvalidatesOnArchiveModification() throws {
        let stage = tempRoot.appendingPathComponent("zip_stage", isDirectory: true)
        let zipURL = tempRoot.appendingPathComponent("dynamic_pack.cbz")

        _ = try writePNG(in: stage, named: "01_封面.png")
        try zipDirectory(stage, to: zipURL)

        let service = ArchiveService()
        let firstList = try service.listImageEntries(in: zipURL)
        XCTAssertEqual(firstList.count, 1)
        XCTAssertEqual(firstList[0].name, "01_封面.png")

        // Modify archive with an additional page (different file size/mtime) without calling invalidateCache
        _ = try writePNG(in: stage, named: "02_内页.png")
        try zipDirectory(stage, to: zipURL)

        let secondList = try service.listImageEntries(in: zipURL)
        XCTAssertEqual(secondList.count, 2, "ArchiveService must invalidate cached index when file changes")
        XCTAssertEqual(secondList.map(\.name), ["01_封面.png", "02_内页.png"])
    }

    // MARK: - 5. Instant Finder Target Preview (V2), Safe Crop Sheet Binding (B5) & CanvasItem fileSize Compat

    @MainActor
    func testInstantTargetPreviewSafeCropSheetAndCanvasItemFileSizeCompat() async throws {
        let suite = "com.ayanamid.loopview.v14.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let l10n = L10n(initialLanguage: .en)
        let settingsStore = SettingsStore(userDefaults: defaults, storageKey: "s_v14", l10n: l10n)
        settingsStore.update { $0.enableSoundEffects = false }

        let store = AppStore(
            imageLoader: ImageLoaderService(archiveService: ArchiveService(), diskCacheDirectory: tempRoot.appendingPathComponent("c_v14", isDirectory: true)),
            reviewStore: ReviewStore(storageURL: tempRoot.appendingPathComponent("r_v14.json")),
            boardStore: CanvasBoardStore(),
            l10n: l10n,
            settingsStore: settingsStore,
            sessionStore: SessionStore(directoryURL: tempRoot.appendingPathComponent("sess_v14", isDirectory: true))
        )

        let dir = tempRoot.appendingPathComponent("finder_folder", isDirectory: true)
        let f1 = try writePNG(in: dir, named: "01_first.png")
        let f2 = try writePNG(in: dir, named: "02_target.png")
        let f3 = try writePNG(in: dir, named: "03_third.png")

        // Opening folder with explicit selectFileURL immediately seeds target item before background scan finishes
        store.openFolder(dir, selectFileURL: f2, switchMode: true)
        XCTAssertEqual(store.activeItem?.name, "02_target.png", "Target file must appear immediately on open")

        for _ in 0..<50 where store.isLoadingFolder || store.allItems.count < 3 {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(store.allItems.count, 3)
        XCTAssertEqual(store.activeItem?.name, "02_target.png")
        XCTAssertEqual(f1.lastPathComponent, "01_first.png")
        XCTAssertEqual(f3.lastPathComponent, "03_third.png")

        // Safe cropTargetItem binding (B5)
        store.openCropSheet(for: store.activeItem)
        XCTAssertEqual(store.cropTargetItem?.name, "02_target.png")
        XCTAssertTrue(store.showCropSheet)
        store.cropTargetItem = nil
        XCTAssertFalse(store.showCropSheet)

        // Legacy CanvasItem JSON without fileSize must decode cleanly with fileSize == 0
        let legacyItemJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "source": { "file": { "_0": "file:///tmp/legacy.png" } },
          "displayName": "legacy.png",
          "x": 10, "y": 20, "width": 300, "height": 200,
          "naturalWidth": 300, "naturalHeight": 200,
          "rotationDegrees": 0, "flipHorizontal": false, "flipVertical": false,
          "zIndex": 1, "opacity": 1.0, "isLocked": false
        }
        """
        let decodedItem = try JSONDecoder().decode(CanvasItem.self, from: Data(legacyItemJSON.utf8))
        XCTAssertEqual(decodedItem.fileSize, 0)
    }
}
