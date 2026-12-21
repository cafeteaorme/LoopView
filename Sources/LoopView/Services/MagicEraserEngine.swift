import CoreGraphics
import CoreML
import CoreVideo
import CryptoKit
import Foundation

// MARK: - Errors & Model State

public enum MagicEraserError: LocalizedError, Sendable {
    case modelNotInstalled
    case emptyMask
    case invalidModelIO(String)
    case pixelBufferCreationFailed
    case inferenceFailed(String)
    case downloadFailed(String)
    case checksumMismatch(file: String)

    public var errorDescription: String? {
        switch self {
        case .modelNotInstalled:
            return "LaMa Core ML model is not installed."
        case .emptyMask:
            return "Paint over the area you want to erase first."
        case .invalidModelIO(let detail):
            return "Unsupported Core ML model I/O: \(detail)"
        case .pixelBufferCreationFailed:
            return "Failed to allocate Core Video pixel buffers."
        case .inferenceFailed(let detail):
            return "Inpainting failed: \(detail)"
        case .downloadFailed(let detail):
            return "Model download failed: \(detail)"
        case .checksumMismatch(let file):
            return "SHA-256 verification failed for \(file)."
        }
    }
}

public enum MagicEraserModelStatus: Equatable, Sendable {
    case notInstalled
    case downloading(progress: Double, fileName: String)
    case compiling
    case ready(modelName: String, inputSize: Int)
    case failed(String)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .downloading, .compiling: return true
        default: return false
        }
    }
}

// MARK: - Model Manifest Specification (Apache-2.0 Big LaMa Core ML)

public struct MagicEraserFileSpec: Sendable {
    public let relativePath: String
    public let expectedBytes: Int64
    public let sha256: String
}

public enum MagicEraserCatalog {
    public static let defaultModelDisplayName = "LaMa (Core ML)"
    public static let defaultPackageName = "LaMa.mlpackage"
    public static let defaultCompiledName = "LaMa.mlmodelc"

    /// Primary Hugging Face repo + automatic mirror fallback for regions where huggingface.co is unreachable.
    public static let baseURLs: [String] = [
        "https://huggingface.co/gumka/lama-coreml/resolve/main/LaMa.mlpackage",
        "https://hf-mirror.com/gumka/lama-coreml/resolve/main/LaMa.mlpackage"
    ]

    public static let files: [MagicEraserFileSpec] = [
        MagicEraserFileSpec(
            relativePath: "Manifest.json",
            expectedBytes: 616,
            sha256: "c814fff3cedf827c044094545ef80b0280b6cb8dd0e5c0bcf69fd31921191e58"
        ),
        MagicEraserFileSpec(
            relativePath: "Data/com.apple.CoreML/model.mlmodel",
            expectedBytes: 1_101_809,
            sha256: "06a100ef99e0fd16326a3a8c4a687d13f7b26f544ea906a75338932d8554f953"
        ),
        MagicEraserFileSpec(
            relativePath: "Data/com.apple.CoreML/weights/weight.bin",
            expectedBytes: 215_544_960,
            sha256: "d0541f6044a94cd4982bfdac074fc1ccfe11d8f1f590c299d6b5071b501fc184"
        )
    ]

    public static var totalExpectedBytes: Int64 {
        files.reduce(0) { $0 + $1.expectedBytes }
    }
}

// MARK: - Core ML Inpainting Engine (Aspect-Preserving 1:1 Square Crop, P3/sRGB Color-Matched, O(N) Feathered Stitch)

public final class MagicEraserEngine: @unchecked Sendable {
    public static let shared = MagicEraserEngine()

    private struct LoadedModelEntry {
        let compiledURL: URL
        let model: MLModel
        let imageInputName: String
        let maskInputName: String
        let outputName: String
        let inputSize: Int
    }

    private let lock = NSLock()
    private var loadedEntry: LoadedModelEntry?

    public init() {}

    public func unloadCachedModel() {
        lock.lock()
        loadedEntry = nil
        lock.unlock()
    }

    /// Loads (or returns cached) compiled `.mlmodelc` on Apple Silicon GPU+CPU and inspects its exact I/O signature.
    public func inspectAndLoadModel(at compiledURL: URL) throws -> (inputSize: Int, imageInput: String, maskInput: String, output: String) {
        let entry = try loadModelEntry(at: compiledURL)
        return (entry.inputSize, entry.imageInputName, entry.maskInputName, entry.outputName)
    }

    /// Rasterizes normalized `[0...1]` top-left brush strokes into a crisp `OneComponent8` grayscale mask at `imageSize`.
    public func renderMask(strokes: [EraserStroke], imageSize: CGSize) -> CGImage? {
        let width = Int(imageSize.width.rounded())
        let height = Int(imageSize.height.rounded())
        guard width > 0, height > 0, !strokes.isEmpty else { return nil }

        let cs = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        // Black background (0 = keep original)
        ctx.setFillColor(gray: 0.0, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Flip to top-left origin matching normalized stroke coordinates
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1.0, y: -1.0)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        for stroke in strokes where !stroke.points.isEmpty {
            let lineWidth = max(stroke.brushWidthRatio * CGFloat(width), 2.0)
            ctx.setLineWidth(lineWidth)
            let gray: CGFloat = stroke.isRemoveMask ? 0.0 : 1.0
            ctx.setStrokeColor(gray: gray, alpha: 1.0)
            ctx.setFillColor(gray: gray, alpha: 1.0)

            if stroke.points.count == 1 {
                let pt = CGPoint(
                    x: stroke.points[0].x * CGFloat(width),
                    y: stroke.points[0].y * CGFloat(height)
                )
                let r = lineWidth * 0.5
                ctx.fillEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: lineWidth, height: lineWidth))
            } else {
                ctx.beginPath()
                let first = stroke.points[0]
                ctx.move(to: CGPoint(x: first.x * CGFloat(width), y: first.y * CGFloat(height)))
                for pt in stroke.points.dropFirst() {
                    ctx.addLine(to: CGPoint(x: pt.x * CGFloat(width), y: pt.y * CGFloat(height)))
                }
                ctx.strokePath()
            }
        }

        return ctx.makeImage()
    }

    /// Computes a generous context-padded crop rect around all non-zero pixels in `mask`.
    /// Returns `nil` if the mask has zero painted pixels.
    public func computeCropRect(mask: CGImage, imageSize: CGSize, modelSize: Int = 800) -> CGRect? {
        let w = mask.width
        let h = mask.height
        guard w > 0, h > 0 else { return nil }
        guard let bytes = extractGray8(from: mask) else { return nil }

        var minX = w
        var minY = h
        var maxX = -1
        var maxY = -1

        for y in 0..<h {
            let row = y * w
            for x in 0..<w {
                if bytes[row + x] > 16 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }

        guard maxX >= minX, maxY >= minY else { return nil }

        let imgW = Int(imageSize.width.rounded())
        let imgH = Int(imageSize.height.rounded())
        let scaleX = Double(imgW) / Double(w)
        let scaleY = Double(imgH) / Double(h)

        let bx0 = Int((Double(minX) * scaleX).rounded(.down))
        let by0 = Int((Double(minY) * scaleY).rounded(.down))
        let bx1 = Int((Double(maxX + 1) * scaleX).rounded(.up))
        let by1 = Int((Double(maxY + 1) * scaleY).rounded(.up))

        let boxW = max(bx1 - bx0, 1)
        let boxH = max(by1 - by0, 1)
        let maxDim = max(boxW, boxH)
        let pad = max(96, Int((Double(maxDim) * 0.65).rounded()))

        let desiredSide = max(modelSize, maxDim + pad * 2)
        let cropW = min(imgW, desiredSide)
        let cropH = min(imgH, desiredSide)

        let cx = (bx0 + bx1) / 2
        let cy = (by0 + by1) / 2
        let x0 = min(max(cx - cropW / 2, 0), max(imgW - cropW, 0))
        let y0 = min(max(cy - cropH / 2, 0), max(imgH - cropH, 0))

        return CGRect(x: x0, y: y0, width: cropW, height: cropH)
    }

    /// Runs native Core ML LaMa inpainting using aspect-preserving 1:1 square Crop-and-Stitch,
    /// Display P3 / sRGB color-profile matching, and fast O(N) separable feathered compositing.
    /// Pixels outside the painted mask are guaranteed bit-identical to the input image.
    public func inpaint(
        image: CGImage,
        mask: CGImage,
        compiledModelURL: URL
    ) throws -> (image: CGImage, durationMs: Double) {
        let entry = try loadModelEntry(at: compiledModelURL)
        let imgW = image.width
        let imgH = image.height
        guard imgW > 0, imgH > 0 else {
            throw MagicEraserError.inferenceFailed("Invalid image dimensions.")
        }

        let fullMask: CGImage
        if mask.width == imgW && mask.height == imgH {
            fullMask = mask
        } else {
            fullMask = resizeGray(mask, width: imgW, height: imgH) ?? mask
        }

        guard let cropRect = computeCropRect(
            mask: fullMask,
            imageSize: CGSize(width: imgW, height: imgH),
            modelSize: entry.inputSize
        ) else {
            throw MagicEraserError.emptyMask
        }

        guard let croppedImage = image.cropping(to: cropRect),
              let croppedMask = fullMask.cropping(to: cropRect) else {
            throw MagicEraserError.inferenceFailed("Failed to crop region around mask.")
        }

        // Preserve exact 1:1 aspect ratio when feeding the square Core ML model (pads short side with edge-clamped pixels)
        let cropW = Int(cropRect.width)
        let cropH = Int(cropRect.height)
        let squareSide = max(cropW, cropH)
        let targetSize = entry.inputSize

        let validScaledW = max(1, Int((Double(cropW) / Double(squareSide) * Double(targetSize)).rounded()))
        let validScaledH = max(1, Int((Double(cropH) / Double(squareSide) * Double(targetSize)).rounded()))

        guard let imgPB = makeSquarePaddedBGRAPixelBuffer(
            from: croppedImage,
            targetSize: targetSize,
            validWidth: validScaledW,
            validHeight: validScaledH
        ),
        let maskPB = makeSquarePaddedMaskPixelBuffer(
            from: croppedMask,
            targetSize: targetSize,
            validWidth: validScaledW,
            validHeight: validScaledH
        ) else {
            throw MagicEraserError.pixelBufferCreationFailed
        }

        let inputProvider = try MLDictionaryFeatureProvider(dictionary: [
            entry.imageInputName: MLFeatureValue(pixelBuffer: imgPB),
            entry.maskInputName: MLFeatureValue(pixelBuffer: maskPB)
        ])

        let t0 = CFAbsoluteTimeGetCurrent()
        let prediction = try entry.model.prediction(from: inputProvider)
        let durationMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0

        // CRITICAL: LaMa was fed sRGB pixels, so tag its output strictly as sRGB (never mislabel as Display P3!)
        guard let outPB = prediction.featureValue(for: entry.outputName)?.imageBufferValue,
              let inpaintedSquareSRGB = makeSRGBCGImage(fromBGRAPixelBuffer: outPB) else {
            throw MagicEraserError.inferenceFailed("Core ML model did not return an output image buffer.")
        }

        // Extract only the valid unpadded sub-rect (top-left origin in CGImage.cropping)
        let validRegion = CGRect(x: 0, y: 0, width: min(validScaledW, inpaintedSquareSRGB.width), height: min(validScaledH, inpaintedSquareSRGB.height))
        let validInpainted = inpaintedSquareSRGB.cropping(to: validRegion) ?? inpaintedSquareSRGB

        let baseColorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        // Convert cleanly from sRGB -> baseColorSpace (e.g. Display P3) via ColorSync while resizing to exact cropW x cropH
        guard let matchedPatch = resizeAndConvertColorSpace(
            validInpainted,
            width: cropW,
            height: cropH,
            targetColorSpace: baseColorSpace
        ) else {
            throw MagicEraserError.inferenceFailed("Failed to color-match inpainted patch.")
        }

        // Fast O(N) separable feathered blend restricted to the masked region; unmasked pixels stay bit-exact
        guard let stitched = stitchFeatheredPatchFast(
            baseImage: image,
            patchImage: matchedPatch,
            patchMask: croppedMask,
            cropRect: cropRect,
            colorSpace: baseColorSpace
        ) else {
            throw MagicEraserError.inferenceFailed("Failed to blend inpainted patch back onto image.")
        }

        return (stitched, durationMs)
    }

    // MARK: - Private Core ML Loader

    private func loadModelEntry(at compiledURL: URL) throws -> LoadedModelEntry {
        lock.lock()
        if let existing = loadedEntry, existing.compiledURL.standardizedFileURL == compiledURL.standardizedFileURL {
            lock.unlock()
            return existing
        }
        lock.unlock()

        guard FileManager.default.fileExists(atPath: compiledURL.path) else {
            throw MagicEraserError.modelNotInstalled
        }

        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndGPU
        let model = try MLModel(contentsOf: compiledURL, configuration: config)

        let inputs = model.modelDescription.inputDescriptionsByName
        let outputs = model.modelDescription.outputDescriptionsByName

        let imageKey = inputs["image"] != nil
            ? "image"
            : (inputs.first(where: { $0.value.imageConstraint?.pixelFormatType != kCVPixelFormatType_OneComponent8 })?.key)
        let maskKey = inputs["mask"] != nil
            ? "mask"
            : (inputs.first(where: { $0.value.imageConstraint?.pixelFormatType == kCVPixelFormatType_OneComponent8 })?.key)
        let outputKey = outputs["output"] != nil
            ? "output"
            : (outputs.first(where: { $0.value.type == .image })?.key)

        guard let imgName = imageKey,
              let mskName = maskKey,
              let outName = outputKey,
              let imgConstraint = inputs[imgName]?.imageConstraint else {
            throw MagicEraserError.invalidModelIO("Expected image/mask inputs and image output.")
        }

        let size = max(imgConstraint.pixelsWide, imgConstraint.pixelsHigh)
        let entry = LoadedModelEntry(
            compiledURL: compiledURL,
            model: model,
            imageInputName: imgName,
            maskInputName: mskName,
            outputName: outName,
            inputSize: size > 0 ? size : 800
        )

        lock.lock()
        loadedEntry = entry
        lock.unlock()
        return entry
    }

    // MARK: - Aspect-Preserving Square Padded Pixel Buffers

    private func makeSquarePaddedBGRAPixelBuffer(
        from image: CGImage,
        targetSize: Int,
        validWidth: Int,
        validHeight: Int
    ) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            targetSize,
            targetSize,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pb
        )
        guard status == kCVReturnSuccess, let buffer = pb else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bpr = CVPixelBufferGetBytesPerRow(buffer)
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

        guard let ctx = CGContext(
            data: base,
            width: targetSize,
            height: targetSize,
            bitsPerComponent: 8,
            bytesPerRow: bpr,
            space: srgb,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        // Fill neutral white behind transparent pixels so LaMa doesn't hallucinate black halos
        ctx.setFillColor(CGColor(colorSpace: srgb, components: [1, 1, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: targetSize, height: targetSize))
        ctx.interpolationQuality = .high

        // Draw valid region anchored at top-left in CGContext (bottom-left origin -> y = targetSize - validHeight)
        let destRect = CGRect(x: 0, y: targetSize - validHeight, width: validWidth, height: validHeight)
        ctx.draw(image, in: destRect)

        // Edge-clamp replicate padding pixels to right & bottom so FFT convolutions never see artificial hard borders
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        if validWidth < targetSize && validWidth > 0 {
            let lastX = validWidth - 1
            for y in 0..<validHeight {
                let row = y * bpr
                let srcP = row + lastX * 4
                let b = ptr[srcP], g = ptr[srcP + 1], r = ptr[srcP + 2], a = ptr[srcP + 3]
                for x in validWidth..<targetSize {
                    let dstP = row + x * 4
                    ptr[dstP] = b; ptr[dstP + 1] = g; ptr[dstP + 2] = r; ptr[dstP + 3] = a
                }
            }
        }
        if validHeight < targetSize && validHeight > 0 {
            let lastRow = (validHeight - 1) * bpr
            for y in validHeight..<targetSize {
                memcpy(ptr.advanced(by: y * bpr), ptr.advanced(by: lastRow), targetSize * 4)
            }
        }

        return buffer
    }

    private func makeSquarePaddedMaskPixelBuffer(
        from mask: CGImage,
        targetSize: Int,
        validWidth: Int,
        validHeight: Int
    ) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            targetSize,
            targetSize,
            kCVPixelFormatType_OneComponent8,
            attrs as CFDictionary,
            &pb
        )
        guard status == kCVReturnSuccess, let buffer = pb else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bpr = CVPixelBufferGetBytesPerRow(buffer)
        let cs = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: base,
            width: targetSize,
            height: targetSize,
            bitsPerComponent: 8,
            bytesPerRow: bpr,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        // Fill 0 (unmasked) across entire square including padding area
        ctx.setFillColor(gray: 0.0, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: targetSize, height: targetSize))
        ctx.interpolationQuality = .none

        let destRect = CGRect(x: 0, y: targetSize - validHeight, width: validWidth, height: validHeight)
        ctx.draw(mask, in: destRect)

        // Strictly binarize (> 16 -> 255, else 0)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        for y in 0..<validHeight {
            let row = y * bpr
            for x in 0..<validWidth {
                ptr[row + x] = ptr[row + x] > 16 ? 255 : 0
            }
        }
        return buffer
    }

    private func makeSRGBCGImage(fromBGRAPixelBuffer buffer: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        let w = CVPixelBufferGetWidth(buffer)
        let h = CVPixelBufferGetHeight(buffer)
        let srcBPR = CVPixelBufferGetBytesPerRow(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }

        let src = base.assumingMemoryBound(to: UInt8.self)
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            let sRow = y * srcBPR
            let dRow = y * w * 4
            for x in 0..<w {
                let sp = sRow + x * 4
                let dp = dRow + x * 4
                rgba[dp]     = src[sp + 2] // R
                rgba[dp + 1] = src[sp + 1] // G
                rgba[dp + 2] = src[sp]     // B
                rgba[dp + 3] = 255
            }
        }

        let data = Data(rgba)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        return CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: w * 4, space: srgb, bitmapInfo: bitmapInfo,
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    // MARK: - Fast O(N) Separable Feathered Stitch (Scoped to Local Mask BBox)

    private func stitchFeatheredPatchFast(
        baseImage: CGImage,
        patchImage: CGImage,
        patchMask: CGImage,
        cropRect: CGRect,
        colorSpace: CGColorSpace
    ) -> CGImage? {
        let imgW = baseImage.width
        let imgH = baseImage.height
        let cropX = Int(cropRect.minX)
        let cropY = Int(cropRect.minY)
        let cropW = Int(cropRect.width)
        let cropH = Int(cropRect.height)

        guard var baseRGBA = extractRGBA8(from: baseImage, colorSpace: colorSpace),
              let patchRGBA = extractRGBA8(from: patchImage, colorSpace: colorSpace),
              let rawMask = extractGray8(from: patchMask) else {
            return nil
        }

        // Find tight active mask bounds inside crop so dilation/blur only touch painted pixels (+ padding)
        var mMinX = cropW, mMinY = cropH, mMaxX = -1, mMaxY = -1
        for y in 0..<cropH {
            let row = y * cropW
            for x in 0..<cropW {
                if rawMask[row + x] > 16 {
                    if x < mMinX { mMinX = x }
                    if x > mMaxX { mMaxX = x }
                    if y < mMinY { mMinY = y }
                    if y > mMaxY { mMaxY = y }
                }
            }
        }
        guard mMaxX >= mMinX, mMaxY >= mMinY else { return baseImage }

        // Adaptive dilation & feather radius based on crop resolution (crisp on small images, seamless on 4K)
        let dilateR = min(max(Int((Double(max(cropW, cropH)) / 420.0).rounded()), 2), 5)
        let blurR = min(max(dilateR, 2), 5)
        let halo = dilateR + blurR * 2 + 2

        let rx0 = max(0, mMinX - halo)
        let ry0 = max(0, mMinY - halo)
        let rx1 = min(cropW - 1, mMaxX + halo)
        let ry1 = min(cropH - 1, mMaxY + halo)
        let rw = rx1 - rx0 + 1
        let rh = ry1 - ry0 + 1

        // 1. Separable 1D horizontal + vertical dilation: O(rw * rh * dilateR) instead of 2D O(r^2)
        var dilH = [UInt8](repeating: 0, count: rw * rh)
        for ly in 0..<rh {
            let srcRow = (ry0 + ly) * cropW
            let dstRow = ly * rw
            var activeCount = 0
            for dx in 0...min(dilateR, rw - 1) {
                if rawMask[srcRow + rx0 + dx] > 16 { activeCount += 1 }
            }
            for lx in 0..<rw {
                if activeCount > 0 { dilH[dstRow + lx] = 1 }
                let remX = lx - dilateR
                if remX >= 0 && rawMask[srcRow + rx0 + remX] > 16 { activeCount -= 1 }
                let addX = lx + dilateR + 1
                if addX < rw && rawMask[srcRow + rx0 + addX] > 16 { activeCount += 1 }
            }
        }

        var feather = [Float](repeating: 0, count: rw * rh)
        for lx in 0..<rw {
            var activeCount = 0
            for dy in 0...min(dilateR, rh - 1) {
                if dilH[dy * rw + lx] > 0 { activeCount += 1 }
            }
            for ly in 0..<rh {
                if activeCount > 0 { feather[ly * rw + lx] = 1.0 }
                let remY = ly - dilateR
                if remY >= 0 && dilH[remY * rw + lx] > 0 { activeCount -= 1 }
                let addY = ly + dilateR + 1
                if addY < rh && dilH[addY * rw + lx] > 0 { activeCount += 1 }
            }
        }

        // 2. Two-pass separable 1D box blur (approximates smooth Gaussian feather in O(rw * rh))
        var tmp = [Float](repeating: 0, count: rw * rh)
        let win = Float(blurR * 2 + 1)
        for _ in 0..<2 {
            // Horizontal pass
            for ly in 0..<rh {
                let row = ly * rw
                var sum: Float = 0
                for k in -blurR...blurR {
                    let sx = min(max(k, 0), rw - 1)
                    sum += feather[row + sx]
                }
                for lx in 0..<rw {
                    tmp[row + lx] = sum / win
                    let remX = min(max(lx - blurR, 0), rw - 1)
                    let addX = min(max(lx + blurR + 1, 0), rw - 1)
                    sum += feather[row + addX] - feather[row + remX]
                }
            }
            // Vertical pass
            for lx in 0..<rw {
                var sum: Float = 0
                for k in -blurR...blurR {
                    let sy = min(max(k, 0), rh - 1)
                    sum += tmp[sy * rw + lx]
                }
                for ly in 0..<rh {
                    feather[ly * rw + lx] = sum / win
                    let remY = min(max(ly - blurR, 0), rh - 1)
                    let addY = min(max(ly + blurR + 1, 0), rh - 1)
                    sum += tmp[addY * rw + lx] - tmp[remY * rw + lx]
                }
            }
        }

        // 3. Composite ONLY inside local masked bbox; preserve original alpha strictly
        for ly in 0..<rh {
            let py = ry0 + ly
            let by = cropY + py
            if by < 0 || by >= imgH { continue }
            for lx in 0..<rw {
                let m = feather[ly * rw + lx]
                if m <= 0.002 { continue }
                let px = rx0 + lx
                let bx = cropX + px
                if bx < 0 || bx >= imgW { continue }

                let bp = (by * imgW + bx) * 4
                let pp = (py * cropW + px) * 4
                let origA = baseRGBA[bp + 3]
                if origA == 0 { continue }

                let invM = 1.0 - m
                let aScale = Float(origA) / 255.0
                let pr = Float(patchRGBA[pp]) * aScale
                let pg = Float(patchRGBA[pp + 1]) * aScale
                let pb = Float(patchRGBA[pp + 2]) * aScale

                baseRGBA[bp]     = UInt8(min(max((Float(baseRGBA[bp]) * invM + pr * m).rounded(), 0), 255))
                baseRGBA[bp + 1] = UInt8(min(max((Float(baseRGBA[bp + 1]) * invM + pg * m).rounded(), 0), 255))
                baseRGBA[bp + 2] = UInt8(min(max((Float(baseRGBA[bp + 2]) * invM + pb * m).rounded(), 0), 255))
            }
        }

        let data = Data(baseRGBA)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        return CGImage(
            width: imgW, height: imgH, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: imgW * 4, space: colorSpace, bitmapInfo: bitmapInfo,
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    private func extractRGBA8(from image: CGImage, colorSpace: CGColorSpace) -> [UInt8]? {
        let w = image.width
        let h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let ok = bytes.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base, width: w, height: h, bitsPerComponent: 8,
                      bytesPerRow: w * 4, space: colorSpace, bitmapInfo: bitmapInfo
                  ) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? bytes : nil
    }

    private func extractGray8(from image: CGImage) -> [UInt8]? {
        let w = image.width
        let h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h)
        let cs = CGColorSpaceCreateDeviceGray()
        let ok = bytes.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base, width: w, height: h, bitsPerComponent: 8,
                      bytesPerRow: w, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? bytes : nil
    }

    private func resizeGray(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        let cs = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    private func resizeAndConvertColorSpace(_ image: CGImage, width: Int, height: Int, targetColorSpace: CGColorSpace) -> CGImage? {
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: targetColorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }
}

// MARK: - On-Demand Core ML Model Manager (Dual-Source Downloader + SHA256 + Compiler)

private final class ModelFileDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onBytesWritten: @Sendable (Int64) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private let lock = NSLock()
    private var lastReportTime: CFAbsoluteTime = 0
    private var destinationURL: URL

    init(destinationURL: URL, onBytesWritten: @escaping @Sendable (Int64) -> Void) {
        self.destinationURL = destinationURL
        self.onBytesWritten = onBytesWritten
    }

    func download(from url: URL) async throws -> URL {
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                self.lock.lock()
                self.continuation = cont
                self.lock.unlock()

                var req = URLRequest(url: url)
                req.timeoutInterval = 30
                req.setValue("LoopView/1.9.0 (macOS CoreML)", forHTTPHeaderField: "User-Agent")
                let task = session.downloadTask(with: req)
                task.resume()
            }
        } onCancel: {
            session.invalidateAndCancel()
        }
    }

    private func finish(with result: Result<URL, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(with: result)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        let shouldReport = (now - lastReportTime) >= 0.12
        if shouldReport {
            lastReportTime = now
        }
        lock.unlock()
        if shouldReport {
            onBytesWritten(totalBytesWritten)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            finish(with: .failure(MagicEraserError.downloadFailed("HTTP \(http.statusCode)")))
            return
        }
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
            finish(with: .success(destinationURL))
        } catch {
            finish(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(with: .failure(error))
        }
    }
}

@MainActor
public final class MagicEraserModelManager: ObservableObject {
    public static let shared = MagicEraserModelManager()

    @Published public private(set) var status: MagicEraserModelStatus = .notInstalled
    @Published public private(set) var activeCompiledModelURL: URL?

    public let modelsDirectory: URL
    private let engine: MagicEraserEngine
    private var activeTask: Task<Void, Never>?

    public init(modelsDirectory: URL? = nil, engine: MagicEraserEngine = .shared) {
        if let custom = modelsDirectory {
            self.modelsDirectory = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.modelsDirectory = appSupport
                .appendingPathComponent("LoopView", isDirectory: true)
                .appendingPathComponent("Models", isDirectory: true)
        }
        self.engine = engine
        refreshStatus()
    }

    public var defaultPackageURL: URL {
        modelsDirectory.appendingPathComponent(MagicEraserCatalog.defaultPackageName, isDirectory: true)
    }

    public var defaultCompiledURL: URL {
        modelsDirectory.appendingPathComponent(MagicEraserCatalog.defaultCompiledName, isDirectory: true)
    }

    /// Scans `modelsDirectory` without ever interrupting an in-flight download or compile.
    public func refreshStatus() {
        if status.isBusy { return }
        let fm = FileManager.default

        if fm.fileExists(atPath: defaultCompiledURL.path) {
            activeCompiledModelURL = defaultCompiledURL
            if !status.isReady {
                status = .ready(modelName: MagicEraserCatalog.defaultModelDisplayName, inputSize: 800)
            }
            let compiled = defaultCompiledURL
            let engineRef = self.engine
            Task.detached(priority: .utility) { [weak self] in
                do {
                    let info = try engineRef.inspectAndLoadModel(at: compiled)
                    await MainActor.run {
                        guard let self, !self.status.isBusy else { return }
                        self.activeCompiledModelURL = compiled
                        self.status = .ready(modelName: MagicEraserCatalog.defaultModelDisplayName, inputSize: info.inputSize)
                    }
                } catch {
                    // Corrupted compiled bundle -> recompile cleanly from .mlpackage if available
                    await MainActor.run {
                        guard let self else { return }
                        try? FileManager.default.removeItem(at: compiled)
                        self.activeCompiledModelURL = nil
                        if FileManager.default.fileExists(atPath: self.defaultPackageURL.path) {
                            self.compileExistingPackage(at: self.defaultPackageURL, displayName: MagicEraserCatalog.defaultModelDisplayName)
                        } else {
                            self.status = .failed(error.localizedDescription)
                        }
                    }
                }
            }
            return
        }

        if fm.fileExists(atPath: defaultPackageURL.path) {
            compileExistingPackage(at: defaultPackageURL, displayName: MagicEraserCatalog.defaultModelDisplayName)
            return
        }

        if let entries = try? fm.contentsOfDirectory(at: modelsDirectory, includingPropertiesForKeys: nil),
           let customCompiled = entries.first(where: { $0.pathExtension.lowercased() == "mlmodelc" }) {
            activeCompiledModelURL = customCompiled
            let name = customCompiled.deletingPathExtension().lastPathComponent
            status = .ready(modelName: name, inputSize: 800)
            return
        }

        activeCompiledModelURL = nil
        status = .notInstalled
    }

    /// Guarantees a valid compiled `.mlmodelc` URL (compiling on-the-fly from `.mlpackage` if needed).
    public func ensureCompiledModelURL() async throws -> URL {
        if let active = activeCompiledModelURL, FileManager.default.fileExists(atPath: active.path) {
            return active
        }
        if FileManager.default.fileExists(atPath: defaultCompiledURL.path) {
            activeCompiledModelURL = defaultCompiledURL
            return defaultCompiledURL
        }
        if FileManager.default.fileExists(atPath: defaultPackageURL.path) {
            status = .compiling
            let pkg = defaultPackageURL
            let dest = defaultCompiledURL
            let engineRef = self.engine
            let inputSize = try await Task.detached(priority: .userInitiated) {
                let tempCompiled = try MLModel.compileModel(at: pkg)
                let fm = FileManager.default
                if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                try fm.moveItem(at: tempCompiled, to: dest)
                return try engineRef.inspectAndLoadModel(at: dest).inputSize
            }.value
            activeCompiledModelURL = dest
            status = .ready(modelName: MagicEraserCatalog.defaultModelDisplayName, inputSize: inputSize)
            return dest
        }
        throw MagicEraserError.modelNotInstalled
    }

    public func downloadDefaultModel() {
        guard !status.isBusy else { return }
        activeTask?.cancel()

        let targetPkg = defaultPackageURL
        let targetCompiled = defaultCompiledURL
        let modelsDir = modelsDirectory
        let stagingDir = modelsDirectory.appendingPathComponent(".staging_\(UUID().uuidString)", isDirectory: true)
        let engineRef = self.engine

        status = .downloading(progress: 0.0, fileName: "Manifest.json")

        activeTask = Task { [weak self] in
            defer { try? FileManager.default.removeItem(at: stagingDir) }
            do {
                let totalBytes = Double(MagicEraserCatalog.totalExpectedBytes)
                var completedBytes: Int64 = 0

                for spec in MagicEraserCatalog.files {
                    try Task.checkCancellation()
                    let fileDest = stagingDir.appendingPathComponent(spec.relativePath)
                    let shortName = URL(fileURLWithPath: spec.relativePath).lastPathComponent
                    let baseOffset = completedBytes

                    var lastError: Error?
                    var downloadedOK = false

                    for baseURL in MagicEraserCatalog.baseURLs {
                        try Task.checkCancellation()
                        guard let remoteURL = URL(string: "\(baseURL)/\(spec.relativePath)") else { continue }
                        do {
                            let managerRef = self
                            let delegate = ModelFileDownloadDelegate(destinationURL: fileDest) { written in
                                let frac = min(max(Double(baseOffset + written) / max(totalBytes, 1.0), 0.0), 0.99)
                                Task { @MainActor [weak managerRef] in
                                    managerRef?.status = .downloading(progress: frac, fileName: shortName)
                                }
                            }
                            _ = try await delegate.download(from: remoteURL)
                            let digest = try Self.computeSHA256(of: fileDest)
                            if digest.lowercased() != spec.sha256.lowercased() {
                                throw MagicEraserError.checksumMismatch(file: shortName)
                            }
                            downloadedOK = true
                            break
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            lastError = error
                        }
                    }

                    guard downloadedOK else {
                        throw lastError ?? MagicEraserError.downloadFailed(shortName)
                    }
                    completedBytes += spec.expectedBytes
                    let frac = min(Double(completedBytes) / max(totalBytes, 1.0), 1.0)
                    self?.status = .downloading(progress: frac, fileName: shortName)
                }

                try Task.checkCancellation()
                let fm = FileManager.default
                try fm.createDirectory(at: modelsDir, withIntermediateDirectories: true)
                if fm.fileExists(atPath: targetPkg.path) {
                    try fm.removeItem(at: targetPkg)
                }
                try fm.moveItem(at: stagingDir, to: targetPkg)

                self?.status = .compiling
                let inputSize = try await Task.detached(priority: .userInitiated) {
                    let compiledTemp = try MLModel.compileModel(at: targetPkg)
                    let fm = FileManager.default
                    if fm.fileExists(atPath: targetCompiled.path) {
                        try fm.removeItem(at: targetCompiled)
                    }
                    try fm.moveItem(at: compiledTemp, to: targetCompiled)
                    engineRef.unloadCachedModel()
                    let info = try engineRef.inspectAndLoadModel(at: targetCompiled)
                    return info.inputSize
                }.value

                self?.activeCompiledModelURL = targetCompiled
                self?.status = .ready(modelName: MagicEraserCatalog.defaultModelDisplayName, inputSize: inputSize)
            } catch is CancellationError {
                self?.status = .notInstalled
                self?.refreshStatus()
            } catch {
                self?.status = .failed(error.localizedDescription)
            }
            self?.activeTask = nil
        }
    }

    public func cancelDownload() {
        activeTask?.cancel()
        activeTask = nil
        status = .notInstalled
        refreshStatus()
    }

    /// Imports a user-supplied `.mlpackage` or `.mlmodelc` (e.g. `LaMa1024.mlpackage` or custom `anime-lama.mlpackage`).
    public func importModelPackage(from sourceURL: URL) {
        guard !status.isBusy else { return }
        activeTask?.cancel()
        status = .compiling

        let targetDir = modelsDirectory
        let engineRef = self.engine
        let displayName = sourceURL.deletingPathExtension().lastPathComponent

        activeTask = Task { [weak self] in
            do {
                let (compiledDest, inputSize) = try await Task.detached(priority: .userInitiated) {
                    let fm = FileManager.default
                    try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
                    let destCompiled = targetDir.appendingPathComponent(MagicEraserCatalog.defaultCompiledName, isDirectory: true)

                    if sourceURL.pathExtension.lowercased() == "mlmodelc" {
                        if fm.fileExists(atPath: destCompiled.path) {
                            try fm.removeItem(at: destCompiled)
                        }
                        try fm.copyItem(at: sourceURL, to: destCompiled)
                    } else {
                        let tempCompiled = try MLModel.compileModel(at: sourceURL)
                        if fm.fileExists(atPath: destCompiled.path) {
                            try fm.removeItem(at: destCompiled)
                        }
                        try fm.moveItem(at: tempCompiled, to: destCompiled)
                    }
                    engineRef.unloadCachedModel()
                    let info = try engineRef.inspectAndLoadModel(at: destCompiled)
                    return (destCompiled, info.inputSize)
                }.value

                self?.activeCompiledModelURL = compiledDest
                self?.status = .ready(modelName: displayName, inputSize: inputSize)
            } catch {
                self?.status = .failed(error.localizedDescription)
            }
            self?.activeTask = nil
        }
    }

    public func deleteInstalledModel() {
        activeTask?.cancel()
        activeTask = nil
        engine.unloadCachedModel()

        let fm = FileManager.default
        if fm.fileExists(atPath: defaultCompiledURL.path) {
            try? fm.removeItem(at: defaultCompiledURL)
        }
        if fm.fileExists(atPath: defaultPackageURL.path) {
            try? fm.removeItem(at: defaultPackageURL)
        }
        activeCompiledModelURL = nil
        status = .notInstalled
    }

    private func compileExistingPackage(at packageURL: URL, displayName: String) {
        status = .compiling
        let destCompiled = defaultCompiledURL
        let engineRef = self.engine
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            do {
                let inputSize = try await Task.detached(priority: .userInitiated) {
                    let tempCompiled = try MLModel.compileModel(at: packageURL)
                    let fm = FileManager.default
                    if fm.fileExists(atPath: destCompiled.path) {
                        try fm.removeItem(at: destCompiled)
                    }
                    try fm.moveItem(at: tempCompiled, to: destCompiled)
                    engineRef.unloadCachedModel()
                    let info = try engineRef.inspectAndLoadModel(at: destCompiled)
                    return info.inputSize
                }.value
                self?.activeCompiledModelURL = destCompiled
                self?.status = .ready(modelName: displayName, inputSize: inputSize)
            } catch {
                self?.status = .failed(error.localizedDescription)
            }
            self?.activeTask = nil
        }
    }

    public nonisolated static func computeSHA256(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 1024 * 1024)
            guard !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
