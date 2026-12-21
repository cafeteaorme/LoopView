import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageEditError: LocalizedError, Sendable {
    case failedToLoadSource(MediaSource)
    case failedToTransform
    case failedToCreateDestination(URL)
    case failedToFinalizeWrite(URL)

    public var errorDescription: String? {
        switch self {
        case .failedToLoadSource(let source):
            return "Unable to load image: \(source.displayName)"
        case .failedToTransform:
            return "Failed to apply image transformation"
        case .failedToCreateDestination(let url):
            return "Unable to create image destination: \(url.lastPathComponent)"
        case .failedToFinalizeWrite(let url):
            return "Failed to write exported image: \(url.lastPathComponent)"
        }
    }
}

/// Non-destructive image editing (crop, rotate, flip, resize) and multi-format batch export service.
public final class ImageEditService: @unchecked Sendable {
    public static let shared = ImageEditService()

    private let imageLoader: ImageLoaderService
    private let retouchEngine: RetouchEngine

    public init(
        imageLoader: ImageLoaderService = .shared,
        retouchEngine: RetouchEngine = .shared
    ) {
        self.imageLoader = imageLoader
        self.retouchEngine = retouchEngine
    }

    // MARK: - Transform & Resize

    /// Apply crop (normalized `[0...1]` top-left coordinates), flips, and clockwise rotation in degrees.
    public func transform(
        image: CGImage,
        rotateDegrees: Int = 0,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false,
        normalizedCropRect: CGRect? = nil
    ) -> CGImage? {
        var working = image

        // 1. Optional normalized crop (origin top-left matching CGImage.cropping)
        if let norm = normalizedCropRect {
            let clampedX = min(max(norm.origin.x, 0), 1)
            let clampedY = min(max(norm.origin.y, 0), 1)
            let clampedW = min(max(norm.size.width, 0.01), 1.0 - clampedX)
            let clampedH = min(max(norm.size.height, 0.01), 1.0 - clampedY)

            let cropRect = CGRect(
                x: (clampedX * CGFloat(working.width)).rounded(),
                y: (clampedY * CGFloat(working.height)).rounded(),
                width: max((clampedW * CGFloat(working.width)).rounded(), 1),
                height: max((clampedH * CGFloat(working.height)).rounded(), 1)
            )
            if let cropped = working.cropping(to: cropRect) {
                working = cropped
            }
        }

        let normalizedRotation = ((rotateDegrees % 360) + 360) % 360
        if normalizedRotation == 0 && !flipHorizontal && !flipVertical {
            return working
        }

        let srcW = CGFloat(working.width)
        let srcH = CGFloat(working.height)

        // Clockwise in screen space corresponds to negative radians in bottom-left CGContext coordinates
        let radians = -CGFloat(normalizedRotation) * .pi / 180.0
        let cosA = abs(cos(radians))
        let sinA = abs(sin(radians))
        let dstW = max(Int((srcW * cosA + srcH * sinA).rounded()), 1)
        let dstH = max(Int((srcW * sinA + srcH * cosA).rounded()), 1)

        let colorSpace = working.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: dstW,
            height: dstH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        ctx.translateBy(x: CGFloat(dstW) * 0.5, y: CGFloat(dstH) * 0.5)
        ctx.rotate(by: radians)
        ctx.scaleBy(x: flipHorizontal ? -1.0 : 1.0, y: flipVertical ? -1.0 : 1.0)
        ctx.draw(working, in: CGRect(x: -srcW * 0.5, y: -srcH * 0.5, width: srcW, height: srcH))
        return ctx.makeImage()
    }

    /// Downscale image preserving aspect ratio when its longest edge exceeds `maxEdgePixels`.
    public func resizeIfNeeded(image: CGImage, maxEdgePixels: Int?) -> CGImage {
        guard let maxEdge = maxEdgePixels, maxEdge > 0 else { return image }
        let srcW = image.width
        let srcH = image.height
        let longest = max(srcW, srcH)
        guard longest > maxEdge else { return image }

        let ratio = CGFloat(maxEdge) / CGFloat(longest)
        let dstW = max(Int((CGFloat(srcW) * ratio).rounded()), 1)
        let dstH = max(Int((CGFloat(srcH) * ratio).rounded()), 1)

        let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: dstW,
            height: dstH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }

        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))
        return ctx.makeImage() ?? image
    }

    // MARK: - Save & Export

    public func saveImage(
        _ image: CGImage,
        to url: URL,
        format: ImageExportFormat,
        quality: Double = 0.9
    ) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let utType: UTType
        switch format {
        case .jpeg: utType = .jpeg
        case .png: utType = .png
        case .heic: utType = .heic
        case .tiff: utType = .tiff
        }

        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            utType.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageEditError.failedToCreateDestination(url)
        }

        var options: [CFString: Any] = [:]
        if format == .jpeg || format == .heic {
            options[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0.1), 1.0)
        }

        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageEditError.failedToFinalizeWrite(url)
        }
    }

    /// Non-destructive Save-As transformed copy of any `MediaSource`.
    @discardableResult
    public func saveTransformedCopy(
        source: MediaSource,
        rotateDegrees: Int = 0,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false,
        normalizedCropRect: CGRect? = nil,
        format: ImageExportFormat? = nil,
        quality: Double = 0.92,
        destinationURL: URL
    ) async throws -> URL {
        guard let original = await imageLoader.loadCGImage(for: source, maxPixelSize: nil) else {
            throw ImageEditError.failedToLoadSource(source)
        }
        guard let transformed = transform(
            image: original,
            rotateDegrees: rotateDegrees,
            flipHorizontal: flipHorizontal,
            flipVertical: flipVertical,
            normalizedCropRect: normalizedCropRect
        ) else {
            throw ImageEditError.failedToTransform
        }

        let resolvedFormat = format ?? Self.inferFormat(from: destinationURL)
        try saveImage(transformed, to: destinationURL, format: resolvedFormat, quality: quality)
        return destinationURL
    }

    /// Non-destructive Save-As retouched copy (applies color adjustments & optional signature overlay).
    @discardableResult
    public func saveRetouchedCopy(
        source: MediaSource,
        recipe: RetouchRecipe,
        format: ImageExportFormat? = nil,
        quality: Double = 0.92,
        destinationURL: URL
    ) async throws -> URL {
        guard let original = await imageLoader.loadCGImage(for: source, maxPixelSize: nil) else {
            throw ImageEditError.failedToLoadSource(source)
        }
        let processed = retouchEngine.apply(recipe: recipe, to: original)
        let resolvedFormat = format ?? Self.inferFormat(from: destinationURL)
        try saveImage(processed, to: destinationURL, format: resolvedFormat, quality: quality)
        return destinationURL
    }

    /// Batch export multiple items to an output directory with optional retouch recipe, format conversion, quality, and max-edge resize.
    public func batchExport(
        items: [MediaItem],
        options: BatchExportOptions,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> [URL] {
        try FileManager.default.createDirectory(at: options.outputDirectory, withIntermediateDirectories: true)

        var exportedURLs: [URL] = []
        exportedURLs.reserveCapacity(items.count)
        let total = items.count
        let activeRecipe: RetouchRecipe? = {
            if let r = options.retouchRecipe, !r.isIdentity { return r }
            return nil
        }()

        for (index, item) in items.enumerated() {
            guard let cg = await imageLoader.loadCGImage(for: item.source, maxPixelSize: nil) else {
                progress?(index + 1, total)
                continue
            }
            let working = activeRecipe.map { retouchEngine.apply(recipe: $0, to: cg) } ?? cg
            let resized = resizeIfNeeded(image: working, maxEdgePixels: options.maxEdgePixels)
            let baseName = (item.name as NSString).deletingPathExtension
            let desiredName = "\(options.filenamePrefix)\(baseName)\(options.filenameSuffix).\(options.format.fileExtension)"
            let dstURL = uniqueOutputURL(in: options.outputDirectory, filename: desiredName)
            try saveImage(resized, to: dstURL, format: options.format, quality: options.quality)
            exportedURLs.append(dstURL)
            progress?(index + 1, total)
        }
        return exportedURLs
    }

    // MARK: - Helpers

    public static func inferFormat(from url: URL) -> ImageExportFormat {
        switch url.pathExtension.lowercased() {
        case "png": return .png
        case "heic", "heif": return .heic
        case "tif", "tiff": return .tiff
        default: return .jpeg
        }
    }

    public func suggestedEditedCopyURL(for item: MediaItem, suffix: String = "_edited") -> URL {
        let ext = item.fileExtension.isEmpty ? "png" : item.fileExtension
        let base = (item.name as NSString).deletingPathExtension
        let directory: URL
        if let fileURL = item.source.fileURL {
            directory = fileURL.deletingLastPathComponent()
        } else if let archiveURL = item.source.archiveContainerURL {
            directory = archiveURL.deletingLastPathComponent()
        } else {
            directory = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory())
        }
        let targetFormat = Self.inferFormat(from: URL(fileURLWithPath: "file.\(ext)"))
        return uniqueOutputURL(in: directory, filename: "\(base)\(suffix).\(targetFormat.fileExtension)")
    }

    private func uniqueOutputURL(in directory: URL, filename: String) -> URL {
        let fm = FileManager.default
        let candidate = directory.appendingPathComponent(filename)
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var counter = 1
        while true {
            let next = directory.appendingPathComponent("\(base)_\(counter).\(ext)")
            if !fm.fileExists(atPath: next.path) {
                return next
            }
            counter += 1
        }
    }
}
