import AppKit
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Internal Cache Box

private final class CGImageBox: NSObject {
    let image: CGImage
    init(_ image: CGImage) {
        self.image = image
    }
}

private final class DecodeCancelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _cancelled
    }

    func cancel() {
        lock.lock()
        _cancelled = true
        lock.unlock()
    }
}

/// Bounded FIFO async concurrency limiter (4-way default) that honors task cancellation so large grids never saturate CPU.
private actor AsyncConcurrencyLimiter {
    private let maxConcurrent: Int
    private var activeCount: Int = 0
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []

    init(limit: Int = 4) {
        self.maxConcurrent = max(limit, 1)
    }

    func withPermit<T: Sendable>(_ operation: @Sendable () async -> T?) async -> T? {
        guard await acquire() else { return nil }
        defer { release() }
        guard !Task.isCancelled else { return nil }
        return await operation()
    }

    private func acquire() async -> Bool {
        if Task.isCancelled { return false }
        if activeCount < maxConcurrent {
            activeCount += 1
            return true
        }
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiters.append((waiterID, continuation))
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: waiterID) }
        }
    }

    private func cancelWaiter(id: UUID) {
        if let idx = waiters.firstIndex(where: { $0.id == id }) {
            let entry = waiters.remove(at: idx)
            entry.continuation.resume(returning: false)
        }
    }

    private func release() {
        while !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.continuation.resume(returning: true)
            return
        }
        activeCount = max(activeCount - 1, 0)
    }
}

/// High-performance asynchronous image loader with in-memory + ~200 MB LRU disk thumbnail cache,
/// cancellable decoding, neighbor prefetching, EXIF/histogram analyzer, and pixel color sampler.
public final class ImageLoaderService: @unchecked Sendable {
    public static let shared = ImageLoaderService()

    private let thumbnailCache: NSCache<NSString, NSImage>
    private let fullImageCache: NSCache<NSString, NSImage>
    private let cgImageCache: NSCache<NSString, CGImageBox>
    private let archiveService: ArchiveService

    public let diskCacheDirectory: URL
    private let maxDiskCacheBytes: Int64
    private let diskQueue = DispatchQueue(label: "com.ayanamid.loopview.thumbDiskCache", qos: .utility)
    private let decodeQueue = DispatchQueue(label: "com.ayanamid.loopview.imageDecode", qos: .userInitiated, attributes: .concurrent)
    private let thumbnailLimiter = AsyncConcurrencyLimiter(limit: 4)
    private let prefetchLock = NSLock()
    private var prefetchTask: Task<Void, Never>?
    private var diskWritesSincePrune: Int = 0
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    public init(
        archiveService: ArchiveService = .shared,
        diskCacheDirectory: URL? = nil,
        maxDiskCacheBytes: Int64 = 200 * 1024 * 1024
    ) {
        self.archiveService = archiveService
        self.maxDiskCacheBytes = max(maxDiskCacheBytes, 8 * 1024 * 1024)

        if let customDir = diskCacheDirectory {
            self.diskCacheDirectory = customDir
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.diskCacheDirectory = caches
                .appendingPathComponent("LoopView", isDirectory: true)
                .appendingPathComponent("thumbs", isDirectory: true)
        }

        let thumb = NSCache<NSString, NSImage>()
        thumb.countLimit = 600
        thumb.totalCostLimit = 256 * 1024 * 1024
        self.thumbnailCache = thumb

        let full = NSCache<NSString, NSImage>()
        full.countLimit = 48
        full.totalCostLimit = 512 * 1024 * 1024
        self.fullImageCache = full

        let cg = NSCache<NSString, CGImageBox>()
        cg.countLimit = 80
        cg.totalCostLimit = 512 * 1024 * 1024
        self.cgImageCache = cg

        setupMemoryPressureHandler()
    }

    deinit {
        memoryPressureSource?.cancel()
        prefetchTask?.cancel()
    }

    private func setupMemoryPressureHandler() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in
            self?.clearMemoryCaches()
        }
        source.resume()
        self.memoryPressureSource = source
    }

    // MARK: - Raw Data

    public func loadImageData(for source: MediaSource) async -> Data? {
        await Task.detached(priority: .userInitiated) { [archiveService] in
            guard !Task.isCancelled else { return nil }
            switch source {
            case .file(let url):
                return try? Data(contentsOf: url, options: .mappedIfSafe)
            case .archiveEntry(let archiveURL, let entryPath):
                return try? archiveService.extractEntry(path: entryPath, from: archiveURL)
            }
        }.value
    }

    // MARK: - Thumbnail & Full-Res Loading (Memory + Disk Cache + Cooperative Cancellation)

    public func loadThumbnail(for source: MediaSource, maxPixelSize: Int = 360) async -> NSImage? {
        let clampedSize = max(maxPixelSize, 64)
        let memKey = "\(source.canonicalKey)#thumb_\(clampedSize)" as NSString
        if let cached = thumbnailCache.object(forKey: memKey) {
            return cached
        }

        guard !Task.isCancelled else { return nil }

        // Compute disk cache key (including FileManager attributes) off the main thread
        let diskKey = await runCancellableDecode { [self] in
            self.computeDiskCacheKey(for: source, maxPixelSize: clampedSize)
        }
        guard !Task.isCancelled, let diskKey else { return nil }

        // Check LRU disk thumbnail cache before hitting full image source
        if let diskCG = await loadThumbnailFromDisk(cacheKey: diskKey) {
            guard !Task.isCancelled else { return nil }
            let nsImage = NSImage(cgImage: diskCG, size: NSSize(width: diskCG.width, height: diskCG.height))
            thumbnailCache.setObject(nsImage, forKey: memKey, cost: diskCG.width * diskCG.height * 4)
            return nsImage
        }

        guard !Task.isCancelled else { return nil }

        guard let cgImage = await loadCGImage(for: source, maxPixelSize: clampedSize) else {
            return nil
        }
        guard !Task.isCancelled else { return nil }

        saveThumbnailToDisk(cgImage, cacheKey: diskKey)

        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        let cost = cgImage.width * cgImage.height * 4
        thumbnailCache.setObject(nsImage, forKey: memKey, cost: cost)
        return nsImage
    }

    public func loadFullImage(for source: MediaSource) async -> NSImage? {
        let key = "\(source.canonicalKey)#full" as NSString
        if let cached = fullImageCache.object(forKey: key) {
            return cached
        }
        guard !Task.isCancelled else { return nil }

        guard let cgImage = await loadCGImage(for: source, maxPixelSize: nil) else {
            return nil
        }
        guard !Task.isCancelled else { return nil }

        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        let cost = cgImage.width * cgImage.height * 4
        fullImageCache.setObject(nsImage, forKey: key, cost: cost)
        return nsImage
    }

    public func loadCGImage(for source: MediaSource, maxPixelSize: Int? = nil) async -> CGImage? {
        let suffix = maxPixelSize.map { "lod_\($0)" } ?? "full"
        let key = "\(source.canonicalKey)#\(suffix)" as NSString
        if let cached = cgImageCache.object(forKey: key) {
            return cached.image
        }
        guard !Task.isCancelled else { return nil }

        let decodeClosure: @Sendable () -> CGImage? = { [archiveService] in
            let imageSource: CGImageSource?
            switch source {
            case .file(let url):
                let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
                imageSource = CGImageSourceCreateWithURL(url as CFURL, opts as CFDictionary)
            case .archiveEntry(let archiveURL, let entryPath):
                guard let data = try? archiveService.extractEntry(path: entryPath, from: archiveURL) else {
                    return nil
                }
                let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
                imageSource = CGImageSourceCreateWithData(data as CFData, opts as CFDictionary)
            }

            guard let src = imageSource else { return nil }
            return Self.decodeCGImage(from: src, maxPixelSize: maxPixelSize)
        }

        // Throttle thumbnail/downsampled decodes through the 4-way concurrency pool so massive grids
        // never saturate all CPU cores or starve main-thread UI interactions.
        let loaded: CGImage?
        if maxPixelSize != nil {
            loaded = await thumbnailLimiter.withPermit { [self] in
                await self.runCancellableDecode(decodeClosure)
            }
        } else {
            loaded = await runCancellableDecode(decodeClosure)
        }

        guard !Task.isCancelled else { return nil }
        if let img = loaded {
            let cost = img.width * img.height * 4
            cgImageCache.setObject(CGImageBox(img), forKey: key, cost: cost)
        }
        return loaded
    }

    /// Runs a synchronous decode closure on `decodeQueue` while cooperatively honoring parent Swift `Task` cancellation.
    private func runCancellableDecode<T: Sendable>(_ work: @escaping @Sendable () -> T?) async -> T? {
        guard !Task.isCancelled else { return nil }
        let cancelBox = DecodeCancelBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                decodeQueue.async {
                    if cancelBox.isCancelled {
                        continuation.resume(returning: nil)
                        return
                    }
                    let result = work()
                    if cancelBox.isCancelled {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: result)
                }
            }
        } onCancel: {
            cancelBox.cancel()
        }
    }

    /// Loads a `CGImage` for a `CanvasItem`, falling back to `embeddedImageBase64` if the original file is unavailable.
    public func loadCGImage(for canvasItem: CanvasItem, maxPixelSize: Int? = nil) async -> CGImage? {
        if let img = await loadCGImage(for: canvasItem.source, maxPixelSize: maxPixelSize) {
            return img
        }
        guard let b64 = canvasItem.embeddedImageBase64,
              let data = Data(base64Encoded: b64) else {
            return nil
        }
        return await runCancellableDecode {
            guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return Self.decodeCGImage(from: src, maxPixelSize: maxPixelSize)
        }
    }

    // MARK: - Neighbor Prefetching (±radius, Screen-Sized Only, Concurrency <= 2)

    /// Cancels any previous prefetch and warms `±radius` neighbor grid thumbnails (360px) and
    /// screen-sized previews (1600px, never full-res) with concurrency capped at 2.
    public func prefetchAround(index: Int, in items: [MediaItem], radius: Int = 3) {
        guard !items.isEmpty, index >= 0, index < items.count, radius > 0 else { return }

        var neighborSources: [MediaSource] = []
        for offset in 1...radius {
            if index + offset < items.count {
                neighborSources.append(items[index + offset].source)
            }
            if index - offset >= 0 {
                neighborSources.append(items[index - offset].source)
            }
        }

        prefetchLock.lock()
        prefetchTask?.cancel()
        prefetchTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            let maxConcurrent = 2
            await withTaskGroup(of: Void.self) { group in
                var iterator = neighborSources.makeIterator()
                var active = 0

                while active < maxConcurrent, let nextSource = iterator.next() {
                    if Task.isCancelled { break }
                    active += 1
                    group.addTask(priority: .utility) { [weak self] in
                        guard let self, !Task.isCancelled else { return }
                        _ = await self.loadThumbnail(for: nextSource, maxPixelSize: 360)
                        guard !Task.isCancelled else { return }
                        _ = await self.loadCGImage(for: nextSource, maxPixelSize: 1600)
                    }
                }

                while await group.next() != nil {
                    active -= 1
                    if Task.isCancelled {
                        group.cancelAll()
                        break
                    }
                    if let nextSource = iterator.next() {
                        active += 1
                        group.addTask(priority: .utility) { [weak self] in
                            guard let self, !Task.isCancelled else { return }
                            _ = await self.loadThumbnail(for: nextSource, maxPixelSize: 360)
                            guard !Task.isCancelled else { return }
                            _ = await self.loadCGImage(for: nextSource, maxPixelSize: 1600)
                        }
                    }
                }
            }
        }
        prefetchLock.unlock()
    }

    public func cancelPrefetch() {
        prefetchLock.lock()
        prefetchTask?.cancel()
        prefetchTask = nil
        prefetchLock.unlock()
    }

    // MARK: - Disk Thumbnail Cache (SHA256 Keyed, ~200 MB LRU Cap)

    public func computeDiskCacheKey(for source: MediaSource, maxPixelSize: Int) -> String {
        var mtime: Int64 = 0
        var size: Int64 = 0
        let targetPath: String
        switch source {
        case .file(let url):
            targetPath = url.standardizedFileURL.path
        case .archiveEntry(let archiveURL, _):
            targetPath = archiveURL.standardizedFileURL.path
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: targetPath) {
            if let mod = attrs[.modificationDate] as? Date {
                mtime = Int64(mod.timeIntervalSince1970)
            }
            if let sz = attrs[.size] as? NSNumber {
                size = sz.int64Value
            }
        }

        let rawKey = "\(source.canonicalKey)|\(mtime)|\(size)|\(maxPixelSize)"
        let digest = SHA256.hash(data: Data(rawKey.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func diskFileURLs(for cacheKey: String) -> (jpg: URL, png: URL) {
        (
            diskCacheDirectory.appendingPathComponent("\(cacheKey).jpg"),
            diskCacheDirectory.appendingPathComponent("\(cacheKey).png")
        )
    }

    private func loadThumbnailFromDisk(cacheKey: String) async -> CGImage? {
        let pair = diskFileURLs(for: cacheKey)
        return await Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return nil }
            let fm = FileManager.default
            let hitURL: URL?
            if fm.fileExists(atPath: pair.jpg.path) {
                hitURL = pair.jpg
            } else if fm.fileExists(atPath: pair.png.path) {
                hitURL = pair.png
            } else {
                hitURL = nil
            }
            guard let url = hitURL else { return nil }

            // Touch mtime for LRU freshness
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)

            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
            return CGImageSourceCreateImageAtIndex(src, 0, opts as CFDictionary)
        }.value
    }

    private func saveThumbnailToDisk(_ image: CGImage, cacheKey: String) {
        let pair = diskFileURLs(for: cacheKey)
        let hasAlpha: Bool
        switch image.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly:
            hasAlpha = true
        default:
            hasAlpha = false
        }
        let targetURL = hasAlpha ? pair.png : pair.jpg
        let utType = hasAlpha ? UTType.png : UTType.jpeg

        diskQueue.async { [weak self] in
            guard let self else { return }
            let fm = FileManager.default
            try? fm.createDirectory(at: self.diskCacheDirectory, withIntermediateDirectories: true)

            if let dest = CGImageDestinationCreateWithURL(targetURL as CFURL, utType.identifier as CFString, 1, nil) {
                var opts: [CFString: Any] = [:]
                if !hasAlpha {
                    opts[kCGImageDestinationLossyCompressionQuality] = 0.86
                }
                CGImageDestinationAddImage(dest, image, opts as CFDictionary)
                CGImageDestinationFinalize(dest)
            }

            self.diskWritesSincePrune += 1
            if self.diskWritesSincePrune >= 25 {
                self.diskWritesSincePrune = 0
                self.pruneDiskCacheIfNeeded()
            }
        }
    }

    public func pruneDiskCacheIfNeeded() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let files = try? fm.contentsOfDirectory(
            at: diskCacheDirectory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return }

        var entries: [(url: URL, size: Int64, mtime: Date)] = []
        var totalSize: Int64 = 0
        for file in files {
            guard let values = try? file.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            let sz = Int64(values.fileSize ?? 0)
            let mt = values.contentModificationDate ?? .distantPast
            entries.append((file, sz, mt))
            totalSize += sz
        }

        guard totalSize > maxDiskCacheBytes else { return }

        // Evict oldest files until under 80% of cap
        let targetBytes = Int64(Double(maxDiskCacheBytes) * 0.8)
        entries.sort { $0.mtime < $1.mtime }
        for entry in entries {
            if totalSize <= targetBytes { break }
            try? fm.removeItem(at: entry.url)
            totalSize -= entry.size
        }
    }

    public func diskCacheByteSize() -> Int64 {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        guard let files = try? fm.contentsOfDirectory(
            at: diskCacheDirectory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        return files.reduce(Int64(0)) { acc, url in
            let sz = (try? url.resourceValues(forKeys: Set(keys)).fileSize) ?? 0
            return acc + Int64(sz)
        }
    }

    public func clearDiskCache() {
        diskQueue.sync {
            try? FileManager.default.removeItem(at: diskCacheDirectory)
        }
    }

    private static func decodeCGImage(from src: CGImageSource, maxPixelSize: Int?) -> CGImage? {
        if let maxSize = maxPixelSize {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: max(maxSize, 64)
            ]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
        } else {
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
            let orientation = (props?[kCGImagePropertyOrientation] as? UInt32) ?? 1
            if orientation != 1 {
                let width = (props?[kCGImagePropertyPixelWidth] as? Int) ?? 0
                let height = (props?[kCGImagePropertyPixelHeight] as? Int) ?? 0
                let maxDim = max(width, height)
                if maxDim > 0 {
                    let options: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceShouldCacheImmediately: true,
                        kCGImageSourceThumbnailMaxPixelSize: maxDim
                    ]
                    if let oriented = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) {
                        return oriented
                    }
                }
            }
            let options: [CFString: Any] = [
                kCGImageSourceShouldCacheImmediately: true
            ]
            return CGImageSourceCreateImageAtIndex(src, 0, options as CFDictionary)
        }
    }

    // MARK: - Fast Header-Only Pixel Size Probing (Zero Pixel Decoding)

    /// Fast header-only dimension probe via `CGImageSourceCopyPropertiesAtIndex` (zero pixel decode).
    /// Accounts for EXIF orientations `5...8` by swapping width and height to match rendered orientation.
    public nonisolated func probePixelSize(for source: MediaSource) -> CGSize? {
        guard case .file(let url) = source else {
            return nil
        }
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, opts as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            return nil
        }

        var width = (props[kCGImagePropertyPixelWidth] as? Int)
            ?? (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
            ?? 0
        var height = (props[kCGImagePropertyPixelHeight] as? Int)
            ?? (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
            ?? 0
        guard width > 0, height > 0 else { return nil }

        let orientation = (props[kCGImagePropertyOrientation] as? Int)
            ?? (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue
            ?? 1
        if orientation >= 5 && orientation <= 8 {
            swap(&width, &height)
        }
        return CGSize(width: width, height: height)
    }

    // MARK: - Metadata & EXIF Extraction

    public func extractMetadata(for source: MediaSource) async -> ImageMetadata? {
        await Task.detached(priority: .utility) { [archiveService] in
            let imageSource: CGImageSource?
            var fileSize: Int64 = 0

            switch source {
            case .file(let url):
                if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                   let sizeNum = attrs[.size] as? NSNumber {
                    fileSize = sizeNum.int64Value
                }
                imageSource = CGImageSourceCreateWithURL(url as CFURL, nil)
            case .archiveEntry(let archiveURL, let entryPath):
                guard let data = try? archiveService.extractEntry(path: entryPath, from: archiveURL) else {
                    return nil
                }
                fileSize = Int64(data.count)
                imageSource = CGImageSourceCreateWithData(data as CFData, nil)
            }

            guard let src = imageSource,
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
                return nil
            }

            var width = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
            var height = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
            let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
            if orientation >= 5 && orientation <= 8 {
                swap(&width, &height)
            }

            let uti = CGImageSourceGetType(src) as String?
            let formatName: String
            if let uti {
                formatName = uti.split(separator: ".").last.map { String($0).uppercased() } ?? source.fileExtension.uppercased()
            } else {
                formatName = source.fileExtension.uppercased()
            }

            let profileName = props[kCGImagePropertyProfileName] as? String
            let colorModel = props[kCGImagePropertyColorModel] as? String
            let colorSpace = profileName ?? colorModel
            let bitDepth = props[kCGImagePropertyDepth] as? Int
            let dpi = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.intValue

            let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]

            let cameraMake = tiff?[kCGImagePropertyTIFFMake] as? String
            let cameraModel = tiff?[kCGImagePropertyTIFFModel] as? String
            let lensModel = exif?[kCGImagePropertyExifLensModel] as? String

            var iso: Int? = nil
            if let isoArray = exif?[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber], let first = isoArray.first {
                iso = first.intValue
            }

            let aperture = (exif?[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue
            let focalLength = (exif?[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue

            var shutterSpeed: String? = nil
            if let exposureTime = (exif?[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue, exposureTime > 0 {
                if exposureTime < 1.0 {
                    let denom = Int((1.0 / exposureTime).rounded())
                    shutterSpeed = "1/\(max(denom, 1)) s"
                } else {
                    shutterSpeed = String(format: "%.1f s", exposureTime)
                }
            }

            var dateTaken: Date? = nil
            if let dateStr = exif?[kCGImagePropertyExifDateTimeOriginal] as? String {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
                dateTaken = formatter.date(from: dateStr)
            }

            return ImageMetadata(
                pixelWidth: width,
                pixelHeight: height,
                fileSize: fileSize,
                format: formatName,
                colorSpace: colorSpace,
                bitDepth: bitDepth,
                dpi: dpi,
                cameraMake: cameraMake,
                cameraModel: cameraModel,
                lensModel: lensModel,
                iso: iso,
                aperture: aperture,
                shutterSpeed: shutterSpeed,
                focalLength: focalLength,
                dateTaken: dateTaken
            )
        }.value
    }

    // MARK: - 256-Bin RGB & Luminance Histogram

    public func computeHistogram(for source: MediaSource) async -> ImageHistogram {
        guard let cg = await loadCGImage(for: source, maxPixelSize: 320) else {
            return .empty
        }
        return await Task.detached(priority: .utility) {
            self.computeHistogram(for: cg)
        }.value
    }

    public func computeHistogram(for image: CGImage) -> ImageHistogram {
        let maxSide = 256
        let srcW = max(image.width, 1)
        let srcH = max(image.height, 1)
        let scale = min(1.0, Double(maxSide) / Double(max(srcW, srcH)))
        let w = max(Int((Double(srcW) * scale).rounded()), 1)
        let h = max(Int((Double(srcH) * scale).rounded()), 1)

        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &pixels,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ) else {
            return .empty
        }

        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        var red = [Int](repeating: 0, count: 256)
        var green = [Int](repeating: 0, count: 256)
        var blue = [Int](repeating: 0, count: 256)
        var lum = [Int](repeating: 0, count: 256)

        let totalBytes = w * h * 4
        var idx = 0
        while idx < totalBytes {
            let r = Int(pixels[idx])
            let g = Int(pixels[idx + 1])
            let b = Int(pixels[idx + 2])
            let a = Int(pixels[idx + 3])
            if a > 0 {
                red[r] += 1
                green[g] += 1
                blue[b] += 1
                let y = min(max(Int((0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)).rounded()), 0), 255)
                lum[y] += 1
            }
            idx += 4
        }

        return ImageHistogram(red: red, green: green, blue: blue, luminance: lum)
    }

    // MARK: - Pixel Color Sampling & Grayscale Conversion

    public func sampleColor(in image: CGImage, atNormalizedPoint point: CGPoint) -> PickedColor? {
        guard point.x >= 0, point.x <= 1, point.y >= 0, point.y <= 1 else { return nil }
        let x = min(max(Int((point.x * CGFloat(image.width)).rounded(.down)), 0), max(image.width - 1, 0))
        let y = min(max(Int((point.y * CGFloat(image.height)).rounded(.down)), 0), max(image.height - 1, 0))
        return sampleColor(in: image, atPixelX: x, y: y)
    }

    public func sampleColor(in image: CGImage, atPixelX x: Int, y: Int) -> PickedColor? {
        guard x >= 0, x < image.width, y >= 0, y < image.height else { return nil }
        guard let cropped = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else {
            return nil
        }

        var pixel = [UInt8](repeating: 0, count: 4)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &pixel,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ) else {
            return nil
        }

        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let a = Int(pixel[3])
        if a > 0 && a < 255 {
            let scale = 255.0 / Double(a)
            let r = min(max(Int((Double(pixel[0]) * scale).rounded()), 0), 255)
            let g = min(max(Int((Double(pixel[1]) * scale).rounded()), 0), 255)
            let b = min(max(Int((Double(pixel[2]) * scale).rounded()), 0), 255)
            return PickedColor(r: r, g: g, b: b, a: a)
        }
        return PickedColor(r: Int(pixel[0]), g: Int(pixel[1]), b: Int(pixel[2]), a: a)
    }

    /// Converts an image to Rec.709 grayscale while preserving its original alpha channel (safe for transparent PNG/WebP).
    public func makeGrayscaleImage(from image: CGImage) -> CGImage? {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return nil }

        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &pixels,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ) else {
            return nil
        }

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        let totalBytes = w * h * 4
        var i = 0
        while i < totalBytes {
            let r = Int(pixels[i])
            let g = Int(pixels[i + 1])
            let b = Int(pixels[i + 2])
            // Integer Rec.709 approximation: (54*R + 183*G + 19*B) >> 8 (premultiplied-safe linear transform!)
            let lum = UInt8((54 * r + 183 * g + 19 * b) >> 8)
            pixels[i] = lum
            pixels[i + 1] = lum
            pixels[i + 2] = lum
            // pixels[i + 3] alpha preserved verbatim
            i += 4
        }

        return ctx.makeImage()
    }

    public func clearMemoryCaches() {
        thumbnailCache.removeAllObjects()
        fullImageCache.removeAllObjects()
        cgImageCache.removeAllObjects()
    }

    public func clearCaches() {
        clearMemoryCaches()
        clearDiskCache()
    }
}
