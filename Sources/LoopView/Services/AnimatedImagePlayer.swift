import CoreGraphics
import Foundation
import ImageIO

/// Represents a decoded multi-frame animated image (GIF, APNG, animated WebP)
/// with accurate per-frame durations and bounded memory decode.
public struct AnimatedImageSequence: Sendable {
    public struct Frame: Sendable {
        public let image: CGImage
        public let duration: TimeInterval
    }

    public let frames: [Frame]
    public let totalDuration: TimeInterval

    public var frameCount: Int { frames.count }

    public init(frames: [Frame]) {
        self.frames = frames
        self.totalDuration = frames.reduce(0) { $0 + $1.duration }
    }
}

/// Native ImageIO animated image decoder for GIF, APNG, and animated WebP.
/// Returns `nil` for single-frame static images (zero overhead on regular photos).
public enum AnimatedImageDecoder {
    /// Extensions that may contain multi-frame animations.
    private static let candidateExtensions: Set<String> = ["gif", "webp", "png", "apng"]

    public static func mayBeAnimated(source: MediaSource) -> Bool {
        candidateExtensions.contains(source.fileExtension.lowercased())
    }

    /// Loads an `AnimatedImageSequence` if the source has >= 2 frames; returns `nil` for static images.
    public static func decodeIfAnimated(
        source: MediaSource,
        maxPixelSize: Int = 1440,
        maxFrames: Int = 360
    ) -> AnimatedImageSequence? {
        guard mayBeAnimated(source: source) else { return nil }

        let imageSource: CGImageSource?
        switch source {
        case .file(let url):
            imageSource = CGImageSourceCreateWithURL(url as CFURL, nil)
        case .archiveEntry(let archiveURL, let entryPath):
            if let data = try? ArchiveService.shared.extractEntry(path: entryPath, from: archiveURL) {
                imageSource = CGImageSourceCreateWithData(data as CFData, nil)
            } else {
                imageSource = nil
            }
        }

        guard let cgSource = imageSource else { return nil }
        let totalCount = CGImageSourceGetCount(cgSource)
        guard totalCount > 1 else { return nil }

        let decodeCount = min(totalCount, maxFrames)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]

        var frames: [AnimatedImageSequence.Frame] = []
        frames.reserveCapacity(decodeCount)

        for index in 0..<decodeCount {
            let img = CGImageSourceCreateThumbnailAtIndex(cgSource, index, options as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(cgSource, index, nil)
            guard let frameCG = img else { continue }
            let delay = frameDuration(in: cgSource, at: index)
            frames.append(AnimatedImageSequence.Frame(image: frameCG, duration: delay))
        }

        guard frames.count > 1 else { return nil }
        return AnimatedImageSequence(frames: frames)
    }

    public static func frameDuration(in source: CGImageSource, at index: Int) -> TimeInterval {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return 0.1
        }

        // GIF dictionary
        if let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            if let unclamped = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double, unclamped > 0 {
                return max(unclamped, 0.02)
            }
            if let clamped = gif[kCGImagePropertyGIFDelayTime] as? Double, clamped > 0 {
                return max(clamped, 0.02)
            }
        }

        // APNG dictionary
        if let png = props[kCGImagePropertyPNGDictionary] as? [CFString: Any] {
            if let unclamped = png[kCGImagePropertyAPNGUnclampedDelayTime] as? Double, unclamped > 0 {
                return max(unclamped, 0.02)
            }
            if let clamped = png[kCGImagePropertyAPNGDelayTime] as? Double, clamped > 0 {
                return max(clamped, 0.02)
            }
        }

        // Animated WebP dictionary
        if let webp = props[kCGImagePropertyWebPDictionary] as? [CFString: Any] {
            if let unclamped = webp[kCGImagePropertyWebPUnclampedDelayTime] as? Double, unclamped > 0 {
                return max(unclamped, 0.02)
            }
            if let clamped = webp[kCGImagePropertyWebPDelayTime] as? Double, clamped > 0 {
                return max(clamped, 0.02)
            }
        }

        return 0.1
    }
}
