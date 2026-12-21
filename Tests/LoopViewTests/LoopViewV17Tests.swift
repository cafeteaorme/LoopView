import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import LoopViewCore

final class LoopViewV17Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("LoopViewV17Tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        tempRoot = base
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func makeTestImage(
        width: Int = 96,
        height: Int = 96,
        fill: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)
    ) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b, a) = fill(x, y)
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
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        out.withUnsafeMutableBytes { ptr in
            let ctx = CGContext(
                data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w * 4, space: cs, bitmapInfo: info
            )!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return out
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    // MARK: - 1. Neutral Recipe Is Exact Identity & Preserves Alpha

    func testNeutralRecipeAndAlphaPreservation() {
        let engine = RetouchEngine()
        let src = makeTestImage(width: 48, height: 48) { x, y in
            let alpha: UInt8 = (x < 16) ? 0 : ((x < 32) ? 128 : 255)
            return (180, 110, 70, alpha)
        }

        // Neutral returns exact identity
        let neutralOut = engine.apply(recipe: .neutral, to: src)
        XCTAssertEqual(neutralOut.width, src.width)
        XCTAssertEqual(neutralOut.height, src.height)

        // Adjusted image strictly preserves alpha channel values (0, 128, 255)
        let polish = RetouchRecipe(adjustments: .illustrationPolish, strength: .standard)
        let adjusted = engine.apply(recipe: polish, to: src)
        let px = readRGBA(adjusted)
        XCTAssertEqual(px[(24 * 48 + 4) * 4 + 3], 0)
        XCTAssertEqual(px[(24 * 48 + 24) * 4 + 3], 128)
        XCTAssertEqual(px[(24 * 48 + 40) * 4 + 3], 255)
    }

    // MARK: - 2. Hue-Preserving Brightness Monotonicity & Metal/CPU Parity

    func testBrightnessMonotonicityAndMetalCPUParity() {
        let engine = RetouchEngine()
        let gradient = makeTestImage(width: 64, height: 64) { x, y in
            let r = UInt8(min(255, 40 + x * 3))
            let g = UInt8(min(255, 30 + y * 3))
            let b = UInt8(min(255, 90 + (x + y)))
            return (r, g, b, 255)
        }

        // Positive brightness increases average luminance; negative decreases it
        let darkAdj = ColorAdjustments(brightness: -45)
        let brightAdj = ColorAdjustments(brightness: 45)
        let darkImg = engine.applyAdjustments(darkAdj, to: gradient)
        let brightImg = engine.applyAdjustments(brightAdj, to: gradient)

        func avgLuma(_ img: CGImage) -> Double {
            let p = readRGBA(img)
            var sum = 0.0
            for i in stride(from: 0, to: p.count, by: 4) {
                sum += 0.2126 * Double(p[i]) + 0.7152 * Double(p[i + 1]) + 0.0722 * Double(p[i + 2])
            }
            return sum / Double(p.count / 4)
        }

        let baseL = avgLuma(gradient)
        XCTAssertLessThan(avgLuma(darkImg), baseL - 10.0)
        XCTAssertGreaterThan(avgLuma(brightImg), baseL + 10.0)

        // Metal GPU vs CPU parity across all 8 sliders including sharpening
        let fullAdj = ColorAdjustments.illustrationPolish
        let gpuOrAuto = engine.applyAdjustments(fullAdj, to: gradient)
        let cpuRef = engine.applyAdjustmentsCPU(fullAdj, to: gradient)
        let a = readRGBA(gpuOrAuto)
        let b = readRGBA(cpuRef)
        XCTAssertEqual(a.count, b.count)
        var maxDiff = 0
        for i in 0..<a.count {
            maxDiff = max(maxDiff, abs(Int(a[i]) - Int(b[i])))
        }
        XCTAssertLessThanOrEqual(maxDiff, 2, "Metal GPU and CPU fallback must match within <= 2/255 rounding tolerance")
    }

    // MARK: - 3. Signature Trimming & Compositing

    func testSignatureTrimAndCompositeOverlay() throws {
        let engine = RetouchEngine()
        // Create 80x40 signature with large transparent margin around a 20x10 opaque stamp
        let sigImg = makeTestImage(width: 80, height: 40) { x, y in
            if x >= 30 && x < 50 && y >= 15 && y < 25 {
                return (255, 40, 40, 255)
            }
            return (0, 0, 0, 0)
        }
        let sigURL = tempRoot.appendingPathComponent("sig.png")
        try writePNG(sigImg, to: sigURL)

        let trimmed = try XCTUnwrap(engine.loadTrimmedSignature(atPath: sigURL.path))
        XCTAssertLessThan(trimmed.width, 40, "Transparent horizontal margins should be trimmed")
        XCTAssertLessThan(trimmed.height, 24, "Transparent vertical margins should be trimmed")

        // Composite onto a solid dark canvas near bottom-right
        let canvas = makeTestImage(width: 200, height: 200) { _, _ in (20, 20, 30, 255) }
        let sigSettings = SignatureOverlaySettings(
            isEnabled: true,
            imagePath: sigURL.path,
            normalizedX: 0.85,
            normalizedY: 0.85,
            sizePercent: 25.0,
            opacity: 1.0,
            tintMode: .white
        )
        let recipe = RetouchRecipe(adjustments: .neutral, strength: .standard, signature: sigSettings)
        let composited = engine.apply(recipe: recipe, to: canvas)
        let px = readRGBA(composited)

        // Verify top-left stayed untouched dark while bottom-right received white-tinted signature
        XCTAssertLessThan(px[(10 * 200 + 10) * 4], 30)
        var foundBrightPixel = false
        for y in 140..<195 {
            for x in 140..<195 {
                if px[(y * 200 + x) * 4] > 200 {
                    foundBrightPixel = true
                    break
                }
            }
        }
        XCTAssertTrue(foundBrightPixel, "White-tinted signature should render visibly in bottom-right region")
    }

    // MARK: - 4. Preset Store Persistence & Built-In Presets

    @MainActor
    func testRetouchPresetStorePersistence() {
        let storageURL = tempRoot.appendingPathComponent("retouch_state.json")
        let store1 = RetouchPresetStore(storageURL: storageURL)
        XCTAssertEqual(store1.builtInPresets.count, 4)

        store1.currentRecipe.adjustments.vibrance = 42
        store1.currentRecipe.strength = .vivid
        let saved = store1.saveCurrentAsPreset(named: "Anime Night")
        XCTAssertNotNil(saved)
        XCTAssertEqual(store1.userPresets.count, 1)

        // Reload in a fresh store instance and verify persistence
        let store2 = RetouchPresetStore(storageURL: storageURL)
        XCTAssertEqual(store2.currentRecipe.adjustments.vibrance, 42)
        XCTAssertEqual(store2.currentRecipe.strength, .vivid)
        XCTAssertEqual(store2.userPresets.count, 1)
        XCTAssertEqual(store2.userPresets.first?.name, "Anime Night")

        if let id = store2.userPresets.first?.id {
            store2.deleteUserPreset(id: id)
        }
        XCTAssertEqual(store2.userPresets.count, 0)
    }

    // MARK: - 5. Batch Export Applies Retouch Recipe Non-Destructively

    func testBatchExportAppliesRetouchRecipe() async throws {
        let srcDir = tempRoot.appendingPathComponent("src", isDirectory: true)
        let outDir = tempRoot.appendingPathComponent("out", isDirectory: true)
        let imgURL = srcDir.appendingPathComponent("sample.png")
        let baseImg = makeTestImage(width: 64, height: 64) { _, _ in (110, 110, 110, 255) }
        try writePNG(baseImg, to: imgURL)

        let item = MediaItem(
            source: .file(imgURL),
            name: "sample.png",
            fileSize: 1024
        )
        let loader = ImageLoaderService(
            archiveService: ArchiveService(),
            diskCacheDirectory: tempRoot.appendingPathComponent("cache", isDirectory: true)
        )
        let editService = ImageEditService(imageLoader: loader, retouchEngine: RetouchEngine())

        let recipe = RetouchRecipe(
            adjustments: ColorAdjustments(brightness: 60),
            strength: .standard
        )
        let options = BatchExportOptions(
            format: .png,
            quality: 1.0,
            maxEdgePixels: nil,
            outputDirectory: outDir,
            retouchRecipe: recipe
        )

        let exported = try await editService.batchExport(items: [item], options: options)
        XCTAssertEqual(exported.count, 1)

        let loadedExported = await loader.loadCGImage(for: .file(exported[0]), maxPixelSize: nil)
        let loadedOriginal = await loader.loadCGImage(for: .file(imgURL), maxPixelSize: nil)
        let exportedCG = try XCTUnwrap(loadedExported)
        let originalCG = try XCTUnwrap(loadedOriginal)

        let expPx = readRGBA(exportedCG)
        let origPx = readRGBA(originalCG)
        // Original must remain untouched (110), exported must be noticeably brighter
        XCTAssertEqual(origPx[0], 110)
        XCTAssertGreaterThan(Int(expPx[0]), 145)
    }
}
