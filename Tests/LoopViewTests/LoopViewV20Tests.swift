import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import LoopViewCore

final class LoopViewV20Tests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LoopViewV20Tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir, FileManager.default.fileExists(atPath: tempDir.path) {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // MARK: - 1. Apple Photos Spring & Rubber-Band Physics

    func testAppleSpring1DConvergenceRubberBandAndInertia() {
        var spring = AppleSpring1D(value: 0.0, target: 1.0, velocity: 0.0, response: 0.32, dampingRatio: 0.88)
        for _ in 0..<120 { // 1 second at 120Hz
            spring.step(dt: 1.0 / 120.0)
        }
        XCTAssertTrue(spring.isSettled)
        XCTAssertEqual(spring.value, 1.0, accuracy: 0.002)

        // Rubber-band zoom below 1.0x resists asymptotically (never collapses to 0)
        let pinched = AppleSpringViewportPhysics.rubberBandZoom(rawZoom: 0.3, minZoom: 1.0, maxZoom: 16.0)
        XCTAssertLessThan(pinched, 1.0)
        XCTAssertGreaterThan(pinched, 0.65)

        // Rubber-band zoom above max resists smoothly
        let overZoomed = AppleSpringViewportPhysics.rubberBandZoom(rawZoom: 40.0, minZoom: 1.0, maxZoom: 16.0)
        XCTAssertGreaterThan(overZoomed, 16.0)
        XCTAssertLessThan(overZoomed, 24.0)

        // Rubber-band pan clamp stays inside asymptotic cushion
        let clamped = AppleSpringViewportPhysics.rubberBandClamp(value: 500, min: -100, max: 100, dimension: 200)
        XCTAssertGreaterThan(clamped, 100)
        XCTAssertLessThan(clamped, 300)

        // Inertial velocity decays monotonically to zero
        var vel = CGPoint(x: 900, y: -450)
        for _ in 0..<120 {
            vel = AppleSpringViewportPhysics.decayVelocity(vel, dt: 1.0 / 120.0)
        }
        XCTAssertEqual(vel, .zero)
    }

    // MARK: - 2. One-Click Format Conversion (Auto-Dedupe) & EXIF/GPS Metadata Stripper

    func testQuickConvertSiblingDedupeAndStripMetadataRemovesEXIFAndGPS() async throws {
        // Write a real JPEG containing EXIF + GPS tags
        let srcURL = tempDir.appendingPathComponent("vacation_shot.jpg")
        let img = try makeSolidCGImage(width: 120, height: 80, r: 0.2, g: 0.6, b: 0.85)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(srcURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let dirtyProps: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifUserComment: "Secret GPS Test",
                kCGImagePropertyExifLensModel: "Studio 50mm f/1.2"
            ],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 35.6762,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 139.6503,
                kCGImagePropertyGPSLongitudeRef: "E"
            ]
        ]
        CGImageDestinationAddImage(dest, img, dirtyProps as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let item = MediaItem(
            source: .file(srcURL),
            name: srcURL.lastPathComponent,
            fileSize: 1024,
            modifiedDate: Date(),
            pixelSize: CGSize(width: 120, height: 80)
        )

        let service = ImageEditService()

        // 1) Quick convert to PNG twice -> first creates vacation_shot.png, second auto-dedupes to vacation_shot_1.png
        let png1 = try await service.quickConvert(item: item, to: .png)
        let png2 = try await service.quickConvert(item: item, to: .png)
        XCTAssertEqual(png1.lastPathComponent, "vacation_shot.png")
        XCTAssertEqual(png2.lastPathComponent, "vacation_shot_1.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: png1.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: png2.path))

        // 2) Strip EXIF/GPS metadata copy -> must remove GPS and EXIF dictionaries completely
        let cleanURL = try await service.stripMetadataCopy(item: item)
        XCTAssertEqual(cleanURL.lastPathComponent, "vacation_shot_clean.jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cleanURL.path))

        let cleanSource = try XCTUnwrap(CGImageSourceCreateWithURL(cleanURL as CFURL, nil))
        let cleanProps = (CGImageSourceCopyPropertiesAtIndex(cleanSource, 0, nil) as? [CFString: Any]) ?? [:]
        XCTAssertNil(cleanProps[kCGImagePropertyGPSDictionary], "GPS dictionary must be completely stripped")
        let exif = cleanProps[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertNil(exif?[kCGImagePropertyExifUserComment], "EXIF UserComment must be stripped")
        XCTAssertNil(exif?[kCGImagePropertyExifLensModel], "EXIF LensModel must be stripped")
    }

    // MARK: - 3. Multi-Frame Animated GIF Decoder

    func testAnimatedGIFMultiFrameDecodingAndStaticPNGExclusion() throws {
        let gifURL = tempDir.appendingPathComponent("loop_test.gif")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(gifURL as CFURL, UTType.gif.identifier as CFString, 4, nil))
        let gifProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ]
        CGImageDestinationSetProperties(dest, gifProps as CFDictionary)

        let delays: [Double] = [0.08, 0.12, 0.16, 0.20]
        for (i, delay) in delays.enumerated() {
            let frameImg = try makeSolidCGImage(width: 64, height: 64, r: CGFloat(i) * 0.25, g: 0.4, b: 0.8)
            let frameProps: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: delay]
            ]
            CGImageDestinationAddImage(dest, frameImg, frameProps as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let seq = try XCTUnwrap(AnimatedImageDecoder.decodeIfAnimated(source: .file(gifURL)))
        XCTAssertEqual(seq.frameCount, 4)
        XCTAssertEqual(seq.frames[0].duration, 0.08, accuracy: 0.02)
        XCTAssertEqual(seq.frames[3].duration, 0.20, accuracy: 0.02)
        XCTAssertGreaterThan(seq.totalDuration, 0.4)

        // Static single-frame PNG must return nil
        let staticURL = tempDir.appendingPathComponent("static.png")
        let staticImg = try makeSolidCGImage(width: 40, height: 40, r: 0.5, g: 0.5, b: 0.5)
        try ImageEditService().saveImage(staticImg, to: staticURL, format: .png)
        XCTAssertNil(AnimatedImageDecoder.decodeIfAnimated(source: .file(staticURL)))
    }

    // MARK: - 4. Native Apple Vision OCR Text Recognition

    func testVisionOCRRecognizesHighContrastRenderedText() async throws {
        let w = 640, h = 180
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [1, 1, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        let text = "LOOPVIEW 2026" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 58),
            .foregroundColor: NSColor.black
        ]
        text.draw(at: CGPoint(x: 60, y: 55), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()

        let rendered = try XCTUnwrap(ctx.makeImage())
        let recognized = try await VisionStudioService.shared.recognizeText(in: rendered)
        XCTAssertTrue(recognized.uppercased().contains("LOOPVIEW"), "Expected Vision OCR to recognize LOOPVIEW, got: \(recognized)")
    }

    // MARK: - 5. Safe Inline File Rename & Store Synchronization

    @MainActor
    func testSafeInlineFileRenamePreservesExtensionAndUpdatesStore() throws {
        let fileA = tempDir.appendingPathComponent("sketch_01.png")
        let fileB = tempDir.appendingPathComponent("sketch_02.png")
        let img = try makeSolidCGImage(width: 48, height: 48, r: 0.3, g: 0.7, b: 0.4)
        let edit = ImageEditService()
        try edit.saveImage(img, to: fileA, format: .png)
        try edit.saveImage(img, to: fileB, format: .png)

        let store = AppStore(isPrimaryWindow: false)
        let itemA = MediaItem(source: .file(fileA), name: fileA.lastPathComponent, fileSize: 100, modifiedDate: Date())
        let itemB = MediaItem(source: .file(fileB), name: fileB.lastPathComponent, fileSize: 100, modifiedDate: Date())
        store.allItems = [itemA, itemB]
        store.filteredItems = [itemA, itemB]
        store.selectItem(itemA, mode: .replace)

        // Reject illegal slash and duplicate collision
        XCTAssertThrowsError(try store.renameItem(itemA, toNewFilename: "bad/name"))
        XCTAssertThrowsError(try store.renameItem(itemA, toNewFilename: "sketch_02"))

        // Valid rename without extension automatically preserves `.png`
        let renamed = try store.renameItem(itemA, toNewFilename: "hero_final")
        XCTAssertEqual(renamed.name, "hero_final.png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileA.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("hero_final.png").path))
        XCTAssertEqual(store.activeItemID, renamed.id)
        XCTAssertTrue(store.selectedItemIDs.contains(renamed.id))
    }

    // MARK: - Helper

    private func makeSolidCGImage(width: Int, height: Int, r: CGFloat, g: CGFloat, b: CGFloat) throws -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [r, g, b, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(ctx.makeImage())
    }
}
