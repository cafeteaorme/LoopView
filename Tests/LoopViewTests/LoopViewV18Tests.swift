import CoreGraphics
import CoreML
import Foundation
import XCTest
@testable import LoopViewCore

final class LoopViewV18Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("LoopViewV18Tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        tempRoot = base
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func makeRGBAImage(
        width: Int,
        height: Int,
        pixel: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)
    ) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b, a) = pixel(x, y)
                let p = (y * width + x) * 4
                let af = Int(a)
                bytes[p] = UInt8((Int(r) * af + 127) / 255)
                bytes[p + 1] = UInt8((Int(g) * af + 127) / 255)
                bytes[p + 2] = UInt8((Int(b) * af + 127) / 255)
                bytes[p + 3] = a
            }
        }
        let data = Data(bytes)
        let provider = CGDataProvider(data: data as CFData)!
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: cs, bitmapInfo: info, provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
    }

    private func readRGBA(_ image: CGImage) -> [UInt8] {
        let w = image.width
        let h = image.height
        var out = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        out.withUnsafeMutableBytes { ptr in
            let ctx = CGContext(
                data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w * 4, space: cs, bitmapInfo: info
            )!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return out
    }

    private func readGray(_ image: CGImage) -> [UInt8] {
        let w = image.width
        let h = image.height
        var out = [UInt8](repeating: 0, count: w * h)
        let cs = CGColorSpaceCreateDeviceGray()
        out.withUnsafeMutableBytes { ptr in
            let ctx = CGContext(
                data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue
            )!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return out
    }

    // MARK: - 1. Brush Mask Rasterization & Right-Click Unpaint Support

    func testStrokeMaskRasterizationAndUnpaint() throws {
        let engine = MagicEraserEngine()
        let paintStroke = EraserStroke(
            points: [CGPoint(x: 0.25, y: 0.5), CGPoint(x: 0.75, y: 0.5)],
            brushWidthRatio: 0.12,
            isRemoveMask: false
        )
        let mask1 = try XCTUnwrap(engine.renderMask(strokes: [paintStroke], imageSize: CGSize(width: 200, height: 200)))
        let g1 = readGray(mask1)
        // Center (100, 100) must be painted white; corner (10, 10) must stay black
        XCTAssertGreaterThan(g1[100 * 200 + 100], 200)
        XCTAssertEqual(g1[10 * 200 + 10], 0)

        // Erasing the center with isRemoveMask == true clears center back to 0 while keeping left/right ends painted
        let eraseCenter = EraserStroke(
            points: [CGPoint(x: 0.5, y: 0.5)],
            brushWidthRatio: 0.16,
            isRemoveMask: true
        )
        let mask2 = try XCTUnwrap(engine.renderMask(strokes: [paintStroke, eraseCenter], imageSize: CGSize(width: 200, height: 200)))
        let g2 = readGray(mask2)
        XCTAssertEqual(g2[100 * 200 + 100], 0)
        XCTAssertGreaterThan(g2[100 * 200 + 55], 200)
    }

    // MARK: - 2. Context-Padded Crop Rect Math & Empty Mask Guard

    func testComputeCropRectContextPaddingAndEmptyMaskGuard() throws {
        let engine = MagicEraserEngine()
        // Empty black mask returns nil
        let emptyStroke = EraserStroke(points: [CGPoint(x: 0.5, y: 0.5)], brushWidthRatio: 0.1, isRemoveMask: true)
        let emptyMask = try XCTUnwrap(engine.renderMask(strokes: [emptyStroke], imageSize: CGSize(width: 400, height: 400)))
        XCTAssertNil(engine.computeCropRect(mask: emptyMask, imageSize: CGSize(width: 2000, height: 2000), modelSize: 800))

        // Small painted dot near (1500, 1600) in a 2400x2000 image yields an 800x800 square crop safely clamped inside bounds
        let dot = EraserStroke(points: [CGPoint(x: 0.625, y: 0.8)], brushWidthRatio: 0.02, isRemoveMask: false)
        let dotMask = try XCTUnwrap(engine.renderMask(strokes: [dot], imageSize: CGSize(width: 2400, height: 2000)))
        let crop = try XCTUnwrap(engine.computeCropRect(mask: dotMask, imageSize: CGSize(width: 2400, height: 2000), modelSize: 800))
        XCTAssertEqual(crop.width, 800)
        XCTAssertEqual(crop.height, 800)
        XCTAssertGreaterThanOrEqual(crop.minX, 0)
        XCTAssertGreaterThanOrEqual(crop.minY, 0)
        XCTAssertLessThanOrEqual(crop.maxX, 2400)
        XCTAssertLessThanOrEqual(crop.maxY, 2000)
        XCTAssertTrue(crop.contains(CGPoint(x: 1500, y: 1600)))
    }

    // MARK: - 3. Model Manager Isolated Status & SHA256 Helper

    @MainActor
    func testModelManagerEmptyDirectoryAndSHA256Helper() throws {
        let isolatedModelsDir = tempRoot.appendingPathComponent("Models", isDirectory: true)
        let manager = MagicEraserModelManager(modelsDirectory: isolatedModelsDir, engine: MagicEraserEngine())
        XCTAssertEqual(manager.status, .notInstalled)
        XCTAssertNil(manager.activeCompiledModelURL)

        let probeFile = tempRoot.appendingPathComponent("hello.txt")
        try Data("loopview-v18".utf8).write(to: probeFile)
        let digest = try MagicEraserModelManager.computeSHA256(of: probeFile)
        XCTAssertEqual(digest.count, 64)
        XCTAssertEqual(digest, digest.lowercased())
    }

    // MARK: - 4. End-to-End Core ML LaMa Inpainting Verification (Runs When Model Is Installed Locally)

    func testRealCoreMLInpaintingPreservesUnmaskedPixelsAndErasesRedBlemish() throws {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let modelsDir = appSupport.appendingPathComponent("LoopView/Models", isDirectory: true)
        let compiledURL = modelsDir.appendingPathComponent(MagicEraserCatalog.defaultCompiledName, isDirectory: true)
        let packageURL = modelsDir.appendingPathComponent(MagicEraserCatalog.defaultPackageName, isDirectory: true)

        var resolvedCompiledURL: URL?
        if FileManager.default.fileExists(atPath: compiledURL.path) {
            resolvedCompiledURL = compiledURL
        } else if FileManager.default.fileExists(atPath: packageURL.path) {
            resolvedCompiledURL = try MLModel.compileModel(at: packageURL)
        }

        guard let modelURL = resolvedCompiledURL else {
            // Skip cleanly on CI runners without the 206 MB optional model installed
            throw XCTSkip("Optional LaMa Core ML model not installed in Application Support.")
        }
        defer {
            if modelURL != compiledURL {
                try? FileManager.default.removeItem(at: modelURL)
            }
        }

        // Build a 1000x800 sky-blue illustration with a red blemish at center (500, 400)
        let canvas = makeRGBAImage(width: 1000, height: 800) { x, y in
            let inBlemish = (x >= 475 && x < 525 && y >= 375 && y < 425)
            return inBlemish ? (240, 20, 20, 255) : (40, 160, 210, 255)
        }

        let engine = MagicEraserEngine()
        let stroke = EraserStroke(
            points: [CGPoint(x: 0.5, y: 0.5)],
            brushWidthRatio: 0.08,
            isRemoveMask: false
        )
        let mask = try XCTUnwrap(engine.renderMask(strokes: [stroke], imageSize: CGSize(width: 1000, height: 800)))
        let (outImage, durationMs) = try engine.inpaint(image: canvas, mask: mask, compiledModelURL: modelURL)

        XCTAssertEqual(outImage.width, 1000)
        XCTAssertEqual(outImage.height, 800)
        XCTAssertGreaterThan(durationMs, 0)

        let outPx = readRGBA(outImage)
        // Center pixel (was bright red R=240,G=20,B=20) should now be smoothly filled with sky-blue (~40,160,210)
        let centerIdx = (400 * 1000 + 500) * 4
        XCTAssertLessThan(Int(outPx[centerIdx]), 80, "Red blemish should be erased")
        XCTAssertGreaterThan(Int(outPx[centerIdx + 2]), 170, "Background blue should be reconstructed")

        // Unmasked corner pixel (10, 10) must be bit-identical to original (40, 160, 210, 255)
        let cornerIdx = (10 * 1000 + 10) * 4
        XCTAssertEqual(outPx[cornerIdx], 40)
        XCTAssertEqual(outPx[cornerIdx + 1], 160)
        XCTAssertEqual(outPx[cornerIdx + 2], 210)
        XCTAssertEqual(outPx[cornerIdx + 3], 255)
    }
}
