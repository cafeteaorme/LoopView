import CoreGraphics
import Foundation
import ImageIO
import Metal
import simd

// MARK: - GPU Parameter Buffer

private struct RetouchUniforms {
    var brightness: Float
    var contrast: Float
    var highlights: Float
    var shadows: Float
    var whites: Float
    var blacks: Float
    var vibrance: Float
    var sharpness: Float
}

// MARK: - Native Metal + CPU Fallback Retouch Engine

/// High-speed native illustration retouch engine.
/// Uses a runtime-compiled Metal compute pipeline on Apple Silicon GPUs (with automatic
/// deterministic CPU fallback) implementing hue-preserving luminance tone mapping,
/// skin-aware vibrance, luma-only unsharp masking, and alpha-preserving PNG signature compositing.
public final class RetouchEngine: @unchecked Sendable {
    public static let shared = RetouchEngine()

    private let metalLock = NSLock()
    private var didInitMetal = false
    private var metalDevice: MTLDevice?
    private var commandQueue: MTLCommandQueue?
    private var tonePipeline: MTLComputePipelineState?
    private var blurHPipeline: MTLComputePipelineState?
    private var sharpenVPipeline: MTLComputePipelineState?

    private let sigCacheLock = NSLock()
    private var cachedSignature: (path: String, mtime: Date?, image: CGImage)?

    public init() {}

    public var isMetalAvailable: Bool {
        ensureMetalInitialized()
        return tonePipeline != nil && commandQueue != nil
    }

    // MARK: - Public Processing API

    /// Applies the full retouch recipe (color adjustments + optional signature overlay) to `image`.
    /// Never mutates source files; preserves image dimensions, ICC profile, and alpha channel.
    public func apply(recipe: RetouchRecipe, to image: CGImage) -> CGImage {
        if recipe.isIdentity {
            return image
        }

        var working = image
        let effective = recipe.effectiveAdjustments
        if !effective.isNeutral {
            working = applyAdjustments(effective, to: working)
        }

        if recipe.signature.hasActiveOverlay,
           let sigPath = recipe.signature.imagePath,
           let sigImage = loadTrimmedSignature(atPath: sigPath) {
            working = compositeSignature(sigImage, settings: recipe.signature, onto: working)
        }

        return working
    }

    /// Applies 8-slider color adjustments using Metal GPU when available, falling back seamlessly to CPU.
    public func applyAdjustments(_ adjustments: ColorAdjustments, to image: CGImage) -> CGImage {
        guard !adjustments.isNeutral else { return image }
        ensureMetalInitialized()
        if let gpuResult = applyAdjustmentsMetal(adjustments, to: image) {
            return gpuResult
        }
        return applyAdjustmentsCPU(adjustments, to: image)
    }

    /// Deterministic CPU reference implementation (identical math to Metal kernels; used as fallback and test oracle).
    public func applyAdjustmentsCPU(_ adjustments: ColorAdjustments, to image: CGImage) -> CGImage {
        guard !adjustments.isNeutral else { return image }
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return image }

        guard let rgba = extractUnpremultipliedRGBA8(from: image) else { return image }
        let count = width * height
        var rgb = [Float](repeating: 0, count: count * 3)
        var alpha = [UInt8](repeating: 255, count: count)

        let inv255: Float = 1.0 / 255.0
        for i in 0..<count {
            let p = i * 4
            let r = Float(rgba[p]) * inv255
            let g = Float(rgba[p + 1]) * inv255
            let b = Float(rgba[p + 2]) * inv255
            alpha[i] = rgba[p + 3]

            let adjusted = Self.evaluateToneAndVibrance(
                r: r, g: g, b: b,
                brightness: Float(adjustments.brightness),
                contrast: Float(adjustments.contrast),
                highlights: Float(adjustments.highlights),
                shadows: Float(adjustments.shadows),
                whites: Float(adjustments.whites),
                blacks: Float(adjustments.blacks),
                vibrance: Float(adjustments.vibrance)
            )
            let o = i * 3
            rgb[o] = adjusted.x
            rgb[o + 1] = adjusted.y
            rgb[o + 2] = adjusted.z
        }

        if adjustments.sharpness > 0.01 {
            let amount = Float(adjustments.sharpness / 100.0 * 1.45)
            // Compute luminance
            var luma = [Float](repeating: 0, count: count)
            for i in 0..<count {
                let o = i * 3
                luma[i] = 0.2126 * rgb[o] + 0.7152 * rgb[o + 1] + 0.0722 * rgb[o + 2]
            }
            // Separable 7-tap Gaussian blur (sigma ~ 1.05) matching Metal kernel
            let weights: [Float] = [0.00598, 0.060626, 0.241843, 0.383103, 0.241843, 0.060626, 0.00598]
            var tempH = [Float](repeating: 0, count: count)
            for y in 0..<height {
                let row = y * width
                for x in 0..<width {
                    var acc: Float = 0
                    for k in -3...3 {
                        let sx = min(max(x + k, 0), width - 1)
                        acc += luma[row + sx] * weights[k + 3]
                    }
                    tempH[row + x] = acc
                }
            }
            for y in 0..<height {
                let row = y * width
                for x in 0..<width {
                    var blurred: Float = 0
                    for k in -3...3 {
                        let sy = min(max(y + k, 0), height - 1)
                        blurred += tempH[sy * width + x] * weights[k + 3]
                    }
                    let idx = row + x
                    let oldL = luma[idx]
                    let delta = (oldL - blurred) * amount
                    let newL = min(max(oldL + delta, 0.0), 1.0)
                    let o = idx * 3
                    let diff = newL - oldL
                    rgb[o] = min(max(rgb[o] + diff, 0.0), 1.0)
                    rgb[o + 1] = min(max(rgb[o + 1] + diff, 0.0), 1.0)
                    rgb[o + 2] = min(max(rgb[o + 2] + diff, 0.0), 1.0)
                }
            }
        }

        var outRGBA = [UInt8](repeating: 0, count: count * 4)
        for i in 0..<count {
            let o = i * 3
            let p = i * 4
            outRGBA[p] = UInt8(min(max((rgb[o] * 255.0).rounded(), 0), 255))
            outRGBA[p + 1] = UInt8(min(max((rgb[o + 1] * 255.0).rounded(), 0), 255))
            outRGBA[p + 2] = UInt8(min(max((rgb[o + 2] * 255.0).rounded(), 0), 255))
            outRGBA[p + 3] = alpha[i]
        }

        return makeCGImage(fromUnpremultipliedRGBA8: outRGBA, width: width, height: height, colorSpace: image.colorSpace) ?? image
    }

    // MARK: - Signature Loading, Trimming & Compositing

    /// Loads a PNG/image signature from disk, trims surrounding transparent margin, and caches by path + mtime.
    public func loadTrimmedSignature(atPath path: String) -> CGImage? {
        let url = URL(fileURLWithPath: path)
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let mtime = attrs?[.modificationDate] as? Date

        sigCacheLock.lock()
        if let cached = cachedSignature, cached.path == path, cached.mtime == mtime {
            sigCacheLock.unlock()
            return cached.image
        }
        sigCacheLock.unlock()

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let raw = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let trimmed = trimTransparentMargin(from: raw, padding: 2) ?? raw

        sigCacheLock.lock()
        cachedSignature = (path: path, mtime: mtime, image: trimmed)
        sigCacheLock.unlock()
        return trimmed
    }

    public func clearSignatureCache() {
        sigCacheLock.lock()
        cachedSignature = nil
        sigCacheLock.unlock()
    }

    /// Crops away fully transparent border pixels (alpha <= 4) while preserving a small padding.
    public func trimTransparentMargin(from image: CGImage, padding: Int = 2) -> CGImage? {
        let w = image.width
        let h = image.height
        guard w > 1, h > 1 else { return image }
        guard let rgba = extractUnpremultipliedRGBA8(from: image) else { return image }

        var minX = w
        var minY = h
        var maxX = -1
        var maxY = -1

        for y in 0..<h {
            let row = y * w * 4
            for x in 0..<w {
                if rgba[row + x * 4 + 3] > 4 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }

        guard maxX >= minX, maxY >= minY else { return image }
        let x0 = max(0, minX - padding)
        let y0 = max(0, minY - padding)
        let x1 = min(w - 1, maxX + padding)
        let y1 = min(h - 1, maxY + padding)
        let rect = CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
        return image.cropping(to: rect) ?? image
    }

    /// Composites a signature image onto `baseImage` according to `settings`.
    public func compositeSignature(
        _ signature: CGImage,
        settings: SignatureOverlaySettings,
        onto baseImage: CGImage
    ) -> CGImage {
        let width = baseImage.width
        let height = baseImage.height
        guard width > 0, height > 0 else { return baseImage }

        let targetRectTopLeft = settings.resolvedRect(
            for: CGSize(width: width, height: height),
            signatureSize: CGSize(width: signature.width, height: signature.height)
        )
        guard targetRectTopLeft.width > 0, targetRectTopLeft.height > 0 else { return baseImage }

        let colorSpace = baseImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return baseImage
        }

        ctx.interpolationQuality = .high
        ctx.draw(baseImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Convert top-left rect to CGContext bottom-left coordinates
        let drawRect = CGRect(
            x: targetRectTopLeft.minX,
            y: CGFloat(height) - targetRectTopLeft.maxY,
            width: targetRectTopLeft.width,
            height: targetRectTopLeft.height
        )

        let finalSig: CGImage
        switch settings.tintMode {
        case .original:
            finalSig = signature
        case .white:
            finalSig = tintImage(signature, r: 1.0, g: 1.0, b: 1.0) ?? signature
        case .black:
            finalSig = tintImage(signature, r: 0.0, g: 0.0, b: 0.0) ?? signature
        }

        ctx.saveGState()
        ctx.setAlpha(CGFloat(min(max(settings.opacity, 0.05), 1.0)))
        ctx.draw(finalSig, in: drawRect)
        ctx.restoreGState()

        return ctx.makeImage() ?? baseImage
    }

    private func tintImage(_ image: CGImage, r: CGFloat, g: CGFloat, b: CGFloat) -> CGImage? {
        let w = image.width
        let h = image.height
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.clip(to: rect, mask: image)
        ctx.setFillColor(CGColor(colorSpace: cs, components: [r, g, b, 1.0])!)
        ctx.fill(rect)
        return ctx.makeImage()
    }

    // MARK: - Core Pixel Math (Shared Between CPU Oracle & Metal Shader)

    @inline(__always)
    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = min(max((x - edge0) / max(edge1 - edge0, 1e-6), 0.0), 1.0)
        return t * t * (3.0 - 2.0 * t)
    }

    @inline(__always)
    private static func evaluateToneAndVibrance(
        r: Float, g: Float, b: Float,
        brightness: Float,
        contrast: Float,
        highlights: Float,
        shadows: Float,
        whites: Float,
        blacks: Float,
        vibrance: Float
    ) -> SIMD3<Float> {
        var c = SIMD3<Float>(r, g, b)

        // 1. Hue-preserving luminance tone adjustments
        let luma = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
        var deltaL: Float = 0.0

        // Brightness (smooth mid-weighted shift)
        if abs(brightness) > 1e-4 {
            let bAmt = (brightness / 100.0) * 0.36
            let weight = 0.35 + 0.65 * (1.0 - pow(abs(luma * 2.0 - 1.0), 1.6))
            deltaL += bAmt * weight
        }

        // Shadows (dark tones 0.0 .. 0.58)
        if abs(shadows) > 1e-4 {
            let sMask = 1.0 - smoothstep(0.0, 0.58, luma)
            deltaL += (shadows / 100.0) * 0.34 * (sMask * sMask)
        }

        // Highlights (bright tones 0.42 .. 1.0)
        if abs(highlights) > 1e-4 {
            let hMask = smoothstep(0.42, 1.0, luma)
            deltaL += (highlights / 100.0) * 0.22 * (hMask * hMask)
        }

        // Blacks (deepest toe 0.0 .. 0.28)
        if abs(blacks) > 1e-4 {
            let kMask = 1.0 - smoothstep(0.0, 0.28, luma)
            deltaL += (blacks / 100.0) * 0.24 * (kMask * kMask)
        }

        // Whites (upper shoulder 0.70 .. 1.0)
        if abs(whites) > 1e-4 {
            let wMask = smoothstep(0.70, 1.0, luma)
            deltaL += (whites / 100.0) * 0.28 * (wMask * wMask)
        }

        if abs(deltaL) > 1e-6 {
            let targetL = min(max(luma + deltaL, 0.0), 1.0)
            if luma > 0.002 {
                let ratio = targetL / luma
                let scaled = c * ratio
                // Soft blend towards additive when lifting near-black or clipping high channels
                let maxComp = max(scaled.x, max(scaled.y, scaled.z))
                if maxComp > 1.0 {
                    let additive = c + SIMD3<Float>(repeating: targetL - luma)
                    let blend = min((maxComp - 1.0) * 2.5, 1.0)
                    c = scaled * (1.0 - blend) + additive * blend
                } else {
                    c = scaled
                }
            } else {
                c = c + SIMD3<Float>(repeating: targetL - luma)
            }
            c = simd_clamp(c, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
        }

        // 2. Smooth contrast around mid-gray (0.5)
        if abs(contrast) > 1e-4 {
            let factor = pow(2.0, (contrast / 100.0) * 0.90)
            c = (c - SIMD3<Float>(repeating: 0.5)) * factor + SIMD3<Float>(repeating: 0.5)
            c = simd_clamp(c, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
        }

        // 3. Skin-aware vibrance (boosts muted hues, protects already-saturated & warm skin tones)
        if abs(vibrance) > 1e-4 {
            let vAmt = vibrance / 100.0
            let maxC = max(c.x, max(c.y, c.z))
            let minC = min(c.x, min(c.y, c.z))
            let sat = maxC - minC
            let l2 = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z

            // Warm skin protection factor (R > G > B in mid-to-high luma)
            let warmBias = max(min((c.x - c.z) * 1.4, 1.0), 0.0) * max(min((c.x - c.y) * 2.2, 1.0), 0.0)
            let skinProtect = warmBias * smoothstep(0.25, 0.75, l2) * 0.45

            let gain: Float
            if vAmt >= 0 {
                gain = vAmt * 1.35 * pow(max(1.0 - sat, 0.0), 0.75) * (1.0 - skinProtect)
            } else {
                gain = vAmt * 0.95
            }
            let gray = SIMD3<Float>(repeating: l2)
            c = gray + (c - gray) * max(1.0 + gain, 0.0)
            c = simd_clamp(c, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
        }

        return c
    }

    // MARK: - Metal GPU Execution

    private func ensureMetalInitialized() {
        metalLock.lock()
        defer { metalLock.unlock() }
        guard !didInitMetal else { return }
        didInitMetal = true

        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            return
        }

        do {
            let library = try device.makeLibrary(source: Self.metalShaderSource, options: nil)
            guard let fTone = library.makeFunction(name: "retouchToneVibrance"),
                  let fBlurH = library.makeFunction(name: "retouchLumaBlurH"),
                  let fSharpV = library.makeFunction(name: "retouchSharpenV") else {
                return
            }
            self.metalDevice = device
            self.commandQueue = queue
            self.tonePipeline = try device.makeComputePipelineState(function: fTone)
            self.blurHPipeline = try device.makeComputePipelineState(function: fBlurH)
            self.sharpenVPipeline = try device.makeComputePipelineState(function: fSharpV)
        } catch {
            // Silently fall back to CPU reference engine if runtime shader compilation fails
            self.metalDevice = nil
            self.commandQueue = nil
            self.tonePipeline = nil
        }
    }

    private func applyAdjustmentsMetal(_ adjustments: ColorAdjustments, to image: CGImage) -> CGImage? {
        guard let device = metalDevice,
              let queue = commandQueue,
              let tonePipe = tonePipeline,
              let blurHPipe = blurHPipeline,
              let sharpVPipe = sharpenVPipeline else {
            return nil
        }

        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return image }
        guard let rgba = extractUnpremultipliedRGBA8(from: image) else { return nil }

        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        texDesc.usage = [.shaderRead, .shaderWrite]
        texDesc.storageMode = .shared

        guard let srcTex = device.makeTexture(descriptor: texDesc),
              let midTex = device.makeTexture(descriptor: texDesc) else {
            return nil
        }

        let bytesPerRow = width * 4
        rgba.withUnsafeBytes { ptr in
            if let base = ptr.baseAddress {
                srcTex.replace(
                    region: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: bytesPerRow
                )
            }
        }

        var uniforms = RetouchUniforms(
            brightness: Float(adjustments.brightness),
            contrast: Float(adjustments.contrast),
            highlights: Float(adjustments.highlights),
            shadows: Float(adjustments.shadows),
            whites: Float(adjustments.whites),
            blacks: Float(adjustments.blacks),
            vibrance: Float(adjustments.vibrance),
            sharpness: Float(adjustments.sharpness)
        )

        guard let cmdBuf = queue.makeCommandBuffer() else { return nil }

        let tgW = min(tonePipe.threadExecutionWidth, 16)
        let tgH = min(max(tonePipe.maxTotalThreadsPerThreadgroup / max(tgW, 1), 1), 16)
        let threadsPerGroup = MTLSize(width: tgW, height: tgH, depth: 1)
        let threadGroups = MTLSize(
            width: (width + tgW - 1) / tgW,
            height: (height + tgH - 1) / tgH,
            depth: 1
        )

        // Pass 1: Tone & Vibrance
        guard let enc1 = cmdBuf.makeComputeCommandEncoder() else { return nil }
        enc1.setComputePipelineState(tonePipe)
        enc1.setTexture(srcTex, index: 0)
        enc1.setTexture(midTex, index: 1)
        enc1.setBytes(&uniforms, length: MemoryLayout<RetouchUniforms>.stride, index: 0)
        enc1.dispatchThreadgroups(threadGroups, threadsPerThreadgroup: threadsPerGroup)
        enc1.endEncoding()

        var finalTex = midTex

        // Pass 2 & 3: Optional Separable Luminance Unsharp Mask
        if adjustments.sharpness > 0.01 {
            let lumaDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .r32Float,
                width: width,
                height: height,
                mipmapped: false
            )
            lumaDesc.usage = [.shaderRead, .shaderWrite]
            lumaDesc.storageMode = .private

            guard let lumaHTex = device.makeTexture(descriptor: lumaDesc),
                  let outTex = device.makeTexture(descriptor: texDesc) else {
                return nil
            }

            guard let enc2 = cmdBuf.makeComputeCommandEncoder() else { return nil }
            enc2.setComputePipelineState(blurHPipe)
            enc2.setTexture(midTex, index: 0)
            enc2.setTexture(lumaHTex, index: 1)
            enc2.dispatchThreadgroups(threadGroups, threadsPerThreadgroup: threadsPerGroup)
            enc2.endEncoding()

            guard let enc3 = cmdBuf.makeComputeCommandEncoder() else { return nil }
            enc3.setComputePipelineState(sharpVPipe)
            enc3.setTexture(midTex, index: 0)
            enc3.setTexture(lumaHTex, index: 1)
            enc3.setTexture(outTex, index: 2)
            enc3.setBytes(&uniforms, length: MemoryLayout<RetouchUniforms>.stride, index: 0)
            enc3.dispatchThreadgroups(threadGroups, threadsPerThreadgroup: threadsPerGroup)
            enc3.endEncoding()

            finalTex = outTex
        }

        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        if cmdBuf.status != .completed {
            return nil
        }

        var outBytes = [UInt8](repeating: 0, count: width * height * 4)
        outBytes.withUnsafeMutableBytes { ptr in
            if let base = ptr.baseAddress {
                finalTex.getBytes(
                    base,
                    bytesPerRow: bytesPerRow,
                    from: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0
                )
            }
        }

        return makeCGImage(fromUnpremultipliedRGBA8: outBytes, width: width, height: height, colorSpace: image.colorSpace)
    }

    // MARK: - Bitmap Extraction & Reconstruction (Alpha-Safe)

    private func extractUnpremultipliedRGBA8(from image: CGImage) -> [UInt8]? {
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        var premul = [UInt8](repeating: 0, count: height * bytesPerRow)

        let cs = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        let ok = premul.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: cs,
                      bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }

        // Unpremultiply only semi-transparent pixels so alpha=255 stays bit-exact
        let count = width * height
        for i in 0..<count {
            let p = i * 4
            let a = premul[p + 3]
            if a > 0 && a < 255 {
                let scale = 255.0 / Double(a)
                premul[p] = UInt8(min((Double(premul[p]) * scale).rounded(), 255))
                premul[p + 1] = UInt8(min((Double(premul[p + 1]) * scale).rounded(), 255))
                premul[p + 2] = UInt8(min((Double(premul[p + 2]) * scale).rounded(), 255))
            }
        }
        return premul
    }

    private func makeCGImage(
        fromUnpremultipliedRGBA8 rgba: [UInt8],
        width: Int,
        height: Int,
        colorSpace: CGColorSpace?
    ) -> CGImage? {
        // Premultiply back for fast CGImage/CoreGraphics display
        var premul = rgba
        let count = width * height
        for i in 0..<count {
            let p = i * 4
            let a = premul[p + 3]
            if a < 255 {
                let f = Int(a)
                premul[p] = UInt8((Int(premul[p]) * f + 127) / 255)
                premul[p + 1] = UInt8((Int(premul[p + 1]) * f + 127) / 255)
                premul[p + 2] = UInt8((Int(premul[p + 2]) * f + 127) / 255)
            }
        }

        let data = Data(premul)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let cs = colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)

        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    // MARK: - Embedded Metal Shading Language Kernels

    private static let metalShaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct RetouchUniforms {
        float brightness;
        float contrast;
        float highlights;
        float shadows;
        float whites;
        float blacks;
        float vibrance;
        float sharpness;
    };

    inline float ss(float e0, float e1, float x) {
        float t = clamp((x - e0) / max(e1 - e0, 1e-6f), 0.0f, 1.0f);
        return t * t * (3.0f - 2.0f * t);
    }

    kernel void retouchToneVibrance(
        texture2d<float, access::read> inTex [[texture(0)]],
        texture2d<float, access::write> outTex [[texture(1)]],
        constant RetouchUniforms &u [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= inTex.get_width() || gid.y >= inTex.get_height()) {
            return;
        }
        float4 px = inTex.read(gid);
        float3 c = px.rgb;

        float luma = dot(c, float3(0.2126f, 0.7152f, 0.0722f));
        float deltaL = 0.0f;

        if (fabs(u.brightness) > 1e-4f) {
            float bAmt = (u.brightness / 100.0f) * 0.36f;
            float weight = 0.35f + 0.65f * (1.0f - pow(fabs(luma * 2.0f - 1.0f), 1.6f));
            deltaL += bAmt * weight;
        }
        if (fabs(u.shadows) > 1e-4f) {
            float sMask = 1.0f - ss(0.0f, 0.58f, luma);
            deltaL += (u.shadows / 100.0f) * 0.34f * (sMask * sMask);
        }
        if (fabs(u.highlights) > 1e-4f) {
            float hMask = ss(0.42f, 1.0f, luma);
            deltaL += (u.highlights / 100.0f) * 0.22f * (hMask * hMask);
        }
        if (fabs(u.blacks) > 1e-4f) {
            float kMask = 1.0f - ss(0.0f, 0.28f, luma);
            deltaL += (u.blacks / 100.0f) * 0.24f * (kMask * kMask);
        }
        if (fabs(u.whites) > 1e-4f) {
            float wMask = ss(0.70f, 1.0f, luma);
            deltaL += (u.whites / 100.0f) * 0.28f * (wMask * wMask);
        }

        if (fabs(deltaL) > 1e-6f) {
            float targetL = clamp(luma + deltaL, 0.0f, 1.0f);
            if (luma > 0.002f) {
                float ratio = targetL / luma;
                float3 scaled = c * ratio;
                float maxComp = max(scaled.r, max(scaled.g, scaled.b));
                if (maxComp > 1.0f) {
                    float3 additive = c + float3(targetL - luma);
                    float blend = min((maxComp - 1.0f) * 2.5f, 1.0f);
                    c = mix(scaled, additive, blend);
                } else {
                    c = scaled;
                }
            } else {
                c = c + float3(targetL - luma);
            }
            c = clamp(c, 0.0f, 1.0f);
        }

        if (fabs(u.contrast) > 1e-4f) {
            float factor = pow(2.0f, (u.contrast / 100.0f) * 0.90f);
            c = clamp((c - float3(0.5f)) * factor + float3(0.5f), 0.0f, 1.0f);
        }

        if (fabs(u.vibrance) > 1e-4f) {
            float vAmt = u.vibrance / 100.0f;
            float maxC = max(c.r, max(c.g, c.b));
            float minC = min(c.r, min(c.g, c.b));
            float sat = maxC - minC;
            float l2 = dot(c, float3(0.2126f, 0.7152f, 0.0722f));

            float warmBias = clamp((c.r - c.b) * 1.4f, 0.0f, 1.0f) * clamp((c.r - c.g) * 2.2f, 0.0f, 1.0f);
            float skinProtect = warmBias * ss(0.25f, 0.75f, l2) * 0.45f;

            float gain = (vAmt >= 0.0f)
                ? (vAmt * 1.35f * pow(max(1.0f - sat, 0.0f), 0.75f) * (1.0f - skinProtect))
                : (vAmt * 0.95f);

            float3 gray = float3(l2);
            c = clamp(gray + (c - gray) * max(1.0f + gain, 0.0f), 0.0f, 1.0f);
        }

        outTex.write(float4(c, px.a), gid);
    }

    constant float GAUSS_W[7] = { 0.00598f, 0.060626f, 0.241843f, 0.383103f, 0.241843f, 0.060626f, 0.00598f };

    kernel void retouchLumaBlurH(
        texture2d<float, access::read> inTex [[texture(0)]],
        texture2d<float, access::write> outLumaH [[texture(1)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        int w = int(inTex.get_width());
        int h = int(inTex.get_height());
        if (int(gid.x) >= w || int(gid.y) >= h) {
            return;
        }
        float acc = 0.0f;
        for (int k = -3; k <= 3; ++k) {
            int sx = clamp(int(gid.x) + k, 0, w - 1);
            float3 rgb = inTex.read(uint2(sx, gid.y)).rgb;
            float luma = dot(rgb, float3(0.2126f, 0.7152f, 0.0722f));
            acc += luma * GAUSS_W[k + 3];
        }
        outLumaH.write(float4(acc, 0.0f, 0.0f, 1.0f), gid);
    }

    kernel void retouchSharpenV(
        texture2d<float, access::read> inTex [[texture(0)]],
        texture2d<float, access::read> inLumaH [[texture(1)]],
        texture2d<float, access::write> outTex [[texture(2)]],
        constant RetouchUniforms &u [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        int w = int(inTex.get_width());
        int h = int(inTex.get_height());
        if (int(gid.x) >= w || int(gid.y) >= h) {
            return;
        }
        float blurred = 0.0f;
        for (int k = -3; k <= 3; ++k) {
            int sy = clamp(int(gid.y) + k, 0, h - 1);
            blurred += inLumaH.read(uint2(gid.x, sy)).r * GAUSS_W[k + 3];
        }
        float4 px = inTex.read(gid);
        float oldL = dot(px.rgb, float3(0.2126f, 0.7152f, 0.0722f));
        float amount = (u.sharpness / 100.0f) * 1.45f;
        float newL = clamp(oldL + (oldL - blurred) * amount, 0.0f, 1.0f);
        float diff = newL - oldL;
        float3 outRGB = clamp(px.rgb + float3(diff), 0.0f, 1.0f);
        outTex.write(float4(outRGB, px.a), gid);
    }
    """
}

// MARK: - Persistent Retouch Preset & Recipe Store

private struct RetouchPersistedState: Codable {
    var currentRecipe: RetouchRecipe
    var userPresets: [RetouchPreset]
}

@MainActor
public final class RetouchPresetStore: ObservableObject {
    public static let shared = RetouchPresetStore()

    @Published public var currentRecipe: RetouchRecipe {
        didSet {
            if currentRecipe != oldValue {
                persist()
            }
        }
    }

    @Published public private(set) var userPresets: [RetouchPreset] = []

    public let storageURL: URL

    public init(storageURL: URL? = nil) {
        if let custom = storageURL {
            self.storageURL = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.storageURL = appSupport
                .appendingPathComponent("LoopView", isDirectory: true)
                .appendingPathComponent("retouch_state.json")
        }

        if let data = try? Data(contentsOf: self.storageURL),
           let decoded = try? JSONDecoder().decode(RetouchPersistedState.self, from: data) {
            self.currentRecipe = decoded.currentRecipe
            self.userPresets = decoded.userPresets
        } else {
            self.currentRecipe = RetouchRecipe(
                adjustments: .illustrationPolish,
                strength: .standard,
                signature: SignatureOverlaySettings()
            )
            self.userPresets = []
        }
    }

    public var builtInPresets: [RetouchPreset] {
        RetouchPreset.builtIns
    }

    public var allPresets: [RetouchPreset] {
        builtInPresets + userPresets
    }

    public func applyPreset(_ preset: RetouchPreset) {
        if preset.isBuiltIn {
            // Built-in presets update tone adjustments & strength while keeping user's signature asset intact
            var updated = currentRecipe
            updated.adjustments = preset.recipe.adjustments
            updated.strength = preset.recipe.strength
            currentRecipe = updated
        } else {
            currentRecipe = preset.recipe
        }
    }

    @discardableResult
    public func saveCurrentAsPreset(named rawName: String) -> RetouchPreset? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let preset = RetouchPreset(
            name: trimmed,
            recipe: currentRecipe,
            isBuiltIn: false,
            localizationKey: nil
        )
        userPresets.append(preset)
        persist()
        return preset
    }

    public func deleteUserPreset(id: UUID) {
        let before = userPresets.count
        userPresets.removeAll { $0.id == id && !$0.isBuiltIn }
        if userPresets.count != before {
            persist()
        }
    }

    public func resetToNeutral() {
        var updated = currentRecipe
        updated.adjustments = .neutral
        updated.strength = .standard
        currentRecipe = updated
    }

    public func resetToIllustrationDefault() {
        var updated = currentRecipe
        updated.adjustments = .illustrationPolish
        updated.strength = .standard
        currentRecipe = updated
    }

    private func persist() {
        let state = RetouchPersistedState(currentRecipe: currentRecipe, userPresets: userPresets)
        let url = storageURL
        guard let data = try? JSONEncoder().encode(state) else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            // Best-effort persistence
        }
    }
}
