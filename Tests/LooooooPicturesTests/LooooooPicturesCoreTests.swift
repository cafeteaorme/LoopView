import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import LooooooPicturesCore

final class LooooooPicturesCoreTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("LooooooPicturesTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        tempRoot = base
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    // MARK: - Fixture Generators

    private func makeQuadrantCGImage(width: Int = 200, height: Int = 100) throws -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            throw NSError(domain: "TestFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot create CGContext"])
        }

        // CGContext origin is bottom-left; top-left in CGImage coords is y in [height/2, height).
        let halfW = CGFloat(width) / 2.0
        let halfH = CGFloat(height) / 2.0

        // Top-left (CGImage y=0..halfH): Pure Red (255, 0, 0)
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 0, 0, 1])!)
        ctx.fill(CGRect(x: 0, y: halfH, width: halfW, height: halfH))

        // Top-right: Pure Green (0, 255, 0)
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0, 1, 0, 1])!)
        ctx.fill(CGRect(x: halfW, y: halfH, width: halfW, height: halfH))

        // Bottom-left: Pure Blue (0, 0, 255)
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0, 0, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: halfW, height: halfH))

        // Bottom-right: Pure White (255, 255, 255)
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!)
        ctx.fill(CGRect(x: halfW, y: 0, width: halfW, height: halfH))

        guard let img = ctx.makeImage() else {
            throw NSError(domain: "TestFixture", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot make CGImage"])
        }
        return img
    }

    private func writePNGFixture(named name: String, width: Int = 200, height: Int = 100) throws -> URL {
        let img = try makeQuadrantCGImage(width: width, height: height)
        let url = tempRoot.appendingPathComponent(name)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "TestFixture", code: 3)
        }
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    private func writeJPEGWithEXIFFixture(named name: String, width: Int = 320, height: Int = 240) throws -> URL {
        let img = try makeQuadrantCGImage(width: width, height: height)
        let url = tempRoot.appendingPathComponent(name)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw NSError(domain: "TestFixture", code: 4)
        }
        let tiffDict: [CFString: Any] = [
            kCGImagePropertyTIFFMake: "Fujifilm",
            kCGImagePropertyTIFFModel: "X-T5"
        ]
        let exifDict: [CFString: Any] = [
            kCGImagePropertyExifLensModel: "XF 35mm f/1.4 R",
            kCGImagePropertyExifISOSpeedRatings: [400],
            kCGImagePropertyExifFNumber: 2.0,
            kCGImagePropertyExifExposureTime: 1.0 / 250.0,
            kCGImagePropertyExifFocalLength: 35.0,
            kCGImagePropertyExifDateTimeOriginal: "2026:03:15 14:30:00"
        ]
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.95,
            kCGImagePropertyTIFFDictionary: tiffDict,
            kCGImagePropertyExifDictionary: exifDict
        ]
        CGImageDestinationAddImage(dest, img, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    private func createZipArchive(named name: String, from directory: URL, storeOnly: Bool = false) throws -> URL {
        let archiveURL = tempRoot.appendingPathComponent(name)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = directory
        var args = ["-q", "-r"]
        if storeOnly {
            args.append("-0")
        }
        args.append(archiveURL.path)
        args.append(".")
        process.arguments = args
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "zip command failed")
        return archiveURL
    }

    // MARK: - 1. Image Loading, EXIF, Histogram, Sampling & Grayscale

    func testImageLoadingEXIFAndHistogram() async throws {
        let pngURL = try writePNGFixture(named: "quadrants.png", width: 200, height: 100)
        let jpegURL = try writeJPEGWithEXIFFixture(named: "studio_exif.jpg", width: 320, height: 240)
        let loader = ImageLoaderService(archiveService: ArchiveService())

        // Thumbnail & full image loading
        let thumb = await loader.loadThumbnail(for: .file(pngURL), maxPixelSize: 80)
        XCTAssertNotNil(thumb)
        XCTAssertLessThanOrEqual(Int(thumb!.size.width), 80)

        let fullCG = await loader.loadCGImage(for: .file(pngURL), maxPixelSize: nil)
        XCTAssertNotNil(fullCG)
        XCTAssertEqual(fullCG?.width, 200)
        XCTAssertEqual(fullCG?.height, 100)

        // Pixel RGB/Hex sampling on known quadrants
        let topLeft = loader.sampleColor(in: fullCG!, atNormalizedPoint: CGPoint(x: 0.25, y: 0.25))
        XCTAssertEqual(topLeft?.hexString, "#FF0000")
        let topRight = loader.sampleColor(in: fullCG!, atNormalizedPoint: CGPoint(x: 0.75, y: 0.25))
        XCTAssertEqual(topRight?.hexString, "#00FF00")
        let bottomLeft = loader.sampleColor(in: fullCG!, atNormalizedPoint: CGPoint(x: 0.25, y: 0.75))
        XCTAssertEqual(bottomLeft?.hexString, "#0000FF")
        let bottomRight = loader.sampleColor(in: fullCG!, atNormalizedPoint: CGPoint(x: 0.75, y: 0.75))
        XCTAssertEqual(bottomRight?.hexString, "#FFFFFF")

        // Histogram verification (256 bins, non-empty peaks at 0 and 255)
        let histogram = loader.computeHistogram(for: fullCG!)
        XCTAssertFalse(histogram.isEmpty)
        XCTAssertEqual(histogram.red.count, 256)
        XCTAssertEqual(histogram.green.count, 256)
        XCTAssertEqual(histogram.blue.count, 256)
        XCTAssertEqual(histogram.luminance.count, 256)
        XCTAssertGreaterThan(histogram.red[255], 0)
        XCTAssertGreaterThan(histogram.green[255], 0)
        XCTAssertGreaterThan(histogram.blue[255], 0)

        // Grayscale conversion
        let gray = loader.makeGrayscaleImage(from: fullCG!)
        XCTAssertNotNil(gray)
        XCTAssertEqual(gray?.width, 200)
        XCTAssertEqual(gray?.height, 100)

        // EXIF extraction on JPEG
        let meta = await loader.extractMetadata(for: .file(jpegURL))
        XCTAssertNotNil(meta)
        XCTAssertEqual(meta?.pixelWidth, 320)
        XCTAssertEqual(meta?.pixelHeight, 240)
        XCTAssertGreaterThan(meta?.fileSize ?? 0, 0)
        XCTAssertEqual(meta?.cameraMake, "Fujifilm")
        XCTAssertEqual(meta?.cameraModel, "X-T5")
        XCTAssertEqual(meta?.formattedCamera, "Fujifilm X-T5")
        XCTAssertEqual(meta?.lensModel, "XF 35mm f/1.4 R")
        XCTAssertEqual(meta?.iso, 400)
        XCTAssertEqual(meta?.aperture ?? 0, 2.0, accuracy: 0.01)
        XCTAssertEqual(meta?.focalLength ?? 0, 35.0, accuracy: 0.01)
        XCTAssertEqual(meta?.shutterSpeed, "1/250 s")
        XCTAssertNotNil(meta?.dateTaken)
    }

    // MARK: - 2. ZIP / CBZ Archive Listing & In-Memory Extraction

    func testArchiveListingAndInMemoryExtraction() async throws {
        let staging = tempRoot.appendingPathComponent("archive_src", isDirectory: true)
        let nested = staging.appendingPathComponent("chapter01", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

        let img1 = try writePNGFixture(named: "src_page1.png", width: 120, height: 80)
        let img2 = try writeJPEGWithEXIFFixture(named: "src_page10.jpg", width: 160, height: 120)
        let img3 = try writePNGFixture(named: "src_page2.png", width: 140, height: 90)

        let dst1 = nested.appendingPathComponent("page1.png")
        let dst2 = nested.appendingPathComponent("page10.jpg")
        let dst3 = nested.appendingPathComponent("page2.png")
        let readme = staging.appendingPathComponent("notes.txt")
        let hidden = nested.appendingPathComponent("._hidden.png")

        try FileManager.default.copyItem(at: img1, to: dst1)
        try FileManager.default.copyItem(at: img2, to: dst2)
        try FileManager.default.copyItem(at: img3, to: dst3)
        try Data("not an image".utf8).write(to: readme)
        try Data("appledouble".utf8).write(to: hidden)

        let deflatedCBZ = try createZipArchive(named: "comic_deflate.cbz", from: staging, storeOnly: false)
        let storedZIP = try createZipArchive(named: "comic_store.zip", from: staging, storeOnly: true)

        let archiveService = ArchiveService()
        let loader = ImageLoaderService(archiveService: archiveService)

        for archiveURL in [deflatedCBZ, storedZIP] {
            let entries = try archiveService.listImageEntries(in: archiveURL)
            XCTAssertEqual(entries.count, 3, "Should ignore non-images and ._ AppleDouble files")
            // Natural sort order: page1, page2, page10
            XCTAssertEqual(entries.map(\.name), ["page1.png", "page2.png", "page10.jpg"])

            // Extract bytes in memory and compare byte-for-byte with original
            let extracted1 = try archiveService.extractEntry(path: entries[0].path, from: archiveURL)
            let original1 = try Data(contentsOf: dst1)
            XCTAssertEqual(extracted1, original1)

            // Decode directly from archive via ImageLoaderService
            let source = MediaSource.archiveEntry(archiveURL: archiveURL, entryPath: entries[2].path)
            let decoded = await loader.loadCGImage(for: source, maxPixelSize: nil)
            XCTAssertNotNil(decoded)
            XCTAssertEqual(decoded?.width, 160)
            XCTAssertEqual(decoded?.height, 120)

            let meta = await loader.extractMetadata(for: source)
            XCTAssertEqual(meta?.cameraModel, "X-T5")
        }

        // Error handling on missing entry
        XCTAssertThrowsError(try archiveService.extractEntry(path: "missing.png", from: deflatedCBZ))
    }

    // MARK: - 3. ReviewStore Persistence & Safe File Move/Copy/Undo

    func testReviewStorePersistenceAndFileOperations() throws {
        let jsonURL = tempRoot.appendingPathComponent("reviews.json")
        let keyA = "/tmp/fake/image_a.png"
        let keyB = "/tmp/fake/image_b.jpg"

        do {
            let store1 = ReviewStore(storageURL: jsonURL)
            store1.setStatus(.approved, for: keyA)
            store1.setRating(5, for: keyA)
            store1.setColorTag(.blue, for: keyA)

            store1.setStatus(.maybe, for: keyB)
            store1.setRating(99, for: keyB) // should clamp to 5
            store1.setColorTag(.purple, for: keyB)
        }

        // Reload in a brand new instance from disk to verify persistence round-trip
        let store2 = ReviewStore(storageURL: jsonURL)
        let metaA = store2.metadata(for: keyA)
        XCTAssertEqual(metaA.status, .approved)
        XCTAssertEqual(metaA.rating, 5)
        XCTAssertEqual(metaA.colorTag, .blue)

        let metaB = store2.metadata(for: keyB)
        XCTAssertEqual(metaB.status, .maybe)
        XCTAssertEqual(metaB.rating, 5)
        XCTAssertEqual(metaB.colorTag, .purple)

        // Resetting all fields prunes empty record cleanly
        store2.setStatus(.none, for: keyB)
        store2.setRating(0, for: keyB)
        store2.setColorTag(.none, for: keyB)
        XCTAssertNil(store2.allRecords()[keyB])

        // Move & Undo with metadata key migration
        let srcFile = try writePNGFixture(named: "move_me.png", width: 64, height: 64)
        let favDir = tempRoot.appendingPathComponent("favorites_dir", isDirectory: true)
        store2.setStatus(.approved, for: srcFile.standardizedFileURL.path)

        let moveRecord = try store2.moveFiles(urls: [srcFile], to: favDir)
        XCTAssertEqual(moveRecord.pairs.count, 1)
        let movedURL = moveRecord.pairs[0].resultingURL
        XCTAssertFalse(FileManager.default.fileExists(atPath: srcFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: movedURL.path))
        XCTAssertEqual(store2.metadata(for: movedURL.standardizedFileURL.path).status, .approved)

        // Undo restores file and migrates review key back
        let undone = try store2.undoLastFileOperation()
        XCTAssertNotNil(undone)
        XCTAssertTrue(FileManager.default.fileExists(atPath: srcFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: movedURL.path))
        XCTAssertEqual(store2.metadata(for: srcFile.standardizedFileURL.path).status, .approved)
    }

    // MARK: - 4. CanvasBoard .looop Round-Trip & Undo/Redo Stack

    func testCanvasBoardRoundTripAndUndoRedo() async throws {
        let imgURL = try writePNGFixture(named: "board_ref.png", width: 180, height: 120)
        let boardURL = tempRoot.appendingPathComponent("character_sheet.looop")

        let item1 = CanvasItem(
            source: .file(imgURL),
            displayName: "Hero Ref",
            x: 120.5,
            y: -45.25,
            width: 360,
            height: 240,
            naturalWidth: 180,
            naturalHeight: 120,
            rotationDegrees: 15.0,
            flipHorizontal: true,
            flipVertical: false,
            zIndex: 3,
            opacity: 0.85,
            isLocked: false
        )
        let originalBoard = CanvasBoardDocument(
            name: "Character Concept Board",
            viewport: CanvasViewportState(offsetX: -80, offsetY: 42, zoom: 1.75),
            items: [item1]
        )

        let store = CanvasBoardStore()
        try store.save(board: originalBoard, to: boardURL, embedImages: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: boardURL.path))

        let loaded = try store.load(from: boardURL)
        XCTAssertEqual(loaded.name, originalBoard.name)
        XCTAssertEqual(loaded.viewport.offsetX, -80, accuracy: 0.001)
        XCTAssertEqual(loaded.viewport.offsetY, 42, accuracy: 0.001)
        XCTAssertEqual(loaded.viewport.zoom, 1.75, accuracy: 0.001)
        XCTAssertEqual(loaded.items.count, 1)

        let loadedItem = loaded.items[0]
        XCTAssertEqual(loadedItem.id, item1.id)
        XCTAssertEqual(loadedItem.x, 120.5, accuracy: 0.001)
        XCTAssertEqual(loadedItem.y, -45.25, accuracy: 0.001)
        XCTAssertEqual(loadedItem.rotationDegrees, 15.0, accuracy: 0.001)
        XCTAssertTrue(loadedItem.flipHorizontal)
        XCTAssertEqual(loadedItem.zIndex, 3)
        XCTAssertNotNil(loadedItem.embeddedImageBase64)

        // Verify embedded fallback loads even after original file is deleted
        try FileManager.default.removeItem(at: imgURL)
        let loader = ImageLoaderService()
        let fallbackImage = await loader.loadCGImage(for: loadedItem, maxPixelSize: nil)
        XCTAssertNotNil(fallbackImage)
        XCTAssertEqual(fallbackImage?.width, 180)
        XCTAssertEqual(fallbackImage?.height, 120)

        // Undo/Redo stack verification
        store.clearHistory()
        XCTAssertFalse(store.canUndo)
        XCTAssertFalse(store.canRedo)

        let stateA = originalBoard
        var stateB = originalBoard
        stateB.name = "Modified Board"

        store.recordSnapshot(stateA)
        XCTAssertTrue(store.canUndo)
        let restoredA = store.undo(current: stateB)
        XCTAssertEqual(restoredA?.name, "Character Concept Board")
        XCTAssertTrue(store.canRedo)

        let redoneB = store.redo(current: stateA)
        XCTAssertEqual(redoneB?.name, "Modified Board")
    }

    // MARK: - 5. ImageEditService Non-Destructive Crop, Rotate & Batch Export

    func testImageEditServiceCropRotateAndBatchExport() async throws {
        let srcURL = try writePNGFixture(named: "editable.png", width: 200, height: 100)
        let originalData = try Data(contentsOf: srcURL)
        let editService = ImageEditService(imageLoader: ImageLoaderService())

        // Non-destructive crop (left half: 100x100) + rotate 90 deg CW -> stays 100x100
        let croppedOut = tempRoot.appendingPathComponent("editable_cropped.png")
        _ = try await editService.saveTransformedCopy(
            source: .file(srcURL),
            rotateDegrees: 90,
            flipHorizontal: false,
            flipVertical: false,
            normalizedCropRect: CGRect(x: 0.0, y: 0.0, width: 0.5, height: 1.0),
            format: .png,
            quality: 1.0,
            destinationURL: croppedOut
        )

        let loader = ImageLoaderService()
        let croppedCG = await loader.loadCGImage(for: .file(croppedOut), maxPixelSize: nil)
        XCTAssertNotNil(croppedCG)
        XCTAssertEqual(croppedCG?.width, 100)
        XCTAssertEqual(croppedCG?.height, 100)

        // Rotate 90 deg without crop swaps 200x100 -> 100x200
        let rotatedOut = tempRoot.appendingPathComponent("editable_rotated.jpg")
        _ = try await editService.saveTransformedCopy(
            source: .file(srcURL),
            rotateDegrees: 90,
            flipHorizontal: true,
            flipVertical: false,
            normalizedCropRect: nil,
            format: .jpeg,
            quality: 0.9,
            destinationURL: rotatedOut
        )
        let rotatedCG = await loader.loadCGImage(for: .file(rotatedOut), maxPixelSize: nil)
        XCTAssertNotNil(rotatedCG)
        XCTAssertEqual(rotatedCG?.width, 100)
        XCTAssertEqual(rotatedCG?.height, 200)

        // Original file MUST remain completely unmodified
        XCTAssertEqual(try Data(contentsOf: srcURL), originalData)

        // Batch export with max-edge resize (200x100 -> 100x50)
        let batchDir = tempRoot.appendingPathComponent("batch_out", isDirectory: true)
        let item1 = MediaItem(source: .file(srcURL))
        let item2 = MediaItem(source: .file(rotatedOut))
        let options = BatchExportOptions(
            format: .jpeg,
            quality: 0.85,
            maxEdgePixels: 100,
            outputDirectory: batchDir,
            filenamePrefix: "exp_",
            filenameSuffix: "_web"
        )

        let exported = try await editService.batchExport(items: [item1, item2], options: options, progress: nil)
        XCTAssertEqual(exported.count, 2)
        for url in exported {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            XCTAssertEqual(url.pathExtension.lowercased(), "jpg")
            let cg = await loader.loadCGImage(for: .file(url), maxPixelSize: nil)
            XCTAssertNotNil(cg)
            XCTAssertLessThanOrEqual(max(cg!.width, cg!.height), 100)
        }
    }

    // MARK: - 6. LocalizationManager (10 Languages + Live Switching)

    @MainActor
    func testLocalizationAll10LanguagesAndLiveSwitching() throws {
        let l10n = L10n(initialLanguage: .en)
        let expectedCodes = AppLanguage.supportedLocaleCodes
        XCTAssertEqual(expectedCodes.count, 10)

        guard let enDict = l10n.loadDictionary(for: "en") else {
            XCTFail("English dictionary failed to load from Bundle.module")
            return
        }
        XCTAssertGreaterThan(enDict.count, 100, "Expected full canonical key set")
        let enKeys = Set(enDict.keys)

        // Verify all 10 language JSONs load cleanly and have 100% key parity
        for code in expectedCodes {
            guard let dict = l10n.loadDictionary(for: code) else {
                XCTFail("Missing locale dictionary for \(code)")
                continue
            }
            let keys = Set(dict.keys)
            XCTAssertEqual(keys, enKeys, "Key mismatch in locale \(code)")
            for (k, v) in dict {
                XCTAssertFalse(v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(code).\(k)")
            }
        }

        // Verify live switching & notification
        var notifiedCodes: [String] = []
        let token = NotificationCenter.default.addObserver(
            forName: .looopLanguageDidChange,
            object: nil,
            queue: nil
        ) { note in
            if let code = note.object as? String {
                notifiedCodes.append(code)
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let switchTargets: [AppLanguage] = [.zhHans, .zhHant, .ja, .ko, .es, .fr, .de, .pt, .ru, .en]
        var browserModeTranslations = Set<String>()
        for lang in switchTargets {
            l10n.setLanguage(lang)
            XCTAssertEqual(l10n.selectedLanguage, lang)
            XCTAssertEqual(l10n.effectiveLocaleCode, lang.rawValue)
            let translated = l10n.t("mode.browser")
            XCTAssertNotEqual(translated, "mode.browser", "Key mode.browser was not translated for \(lang.rawValue)")
            browserModeTranslations.insert(translated)
        }
        XCTAssertEqual(notifiedCodes.count, switchTargets.count)
        XCTAssertGreaterThanOrEqual(browserModeTranslations.count, 8, "Languages should actually differ in translations")

        // Format string test
        l10n.setLanguage(.en)
        let formatted = l10n.t("browser.source.itemCount", 42)
        XCTAssertTrue(formatted.contains("42"))

        // System locale auto-detection
        XCTAssertEqual(L10n.resolveSystemLocaleCode(preferredLanguages: ["zh-Hans-CN"]), "zh-Hans")
        XCTAssertEqual(L10n.resolveSystemLocaleCode(preferredLanguages: ["zh-Hant-TW"]), "zh-Hant")
        XCTAssertEqual(L10n.resolveSystemLocaleCode(preferredLanguages: ["ja-JP"]), "ja")
        XCTAssertEqual(L10n.resolveSystemLocaleCode(preferredLanguages: ["ko-KR"]), "ko")
        XCTAssertEqual(L10n.resolveSystemLocaleCode(preferredLanguages: ["pt-BR"]), "pt")
        XCTAssertEqual(L10n.resolveSystemLocaleCode(preferredLanguages: ["ru-RU"]), "ru")
        XCTAssertEqual(L10n.resolveSystemLocaleCode(preferredLanguages: ["xx-ZZ"]), "en")
    }
}
