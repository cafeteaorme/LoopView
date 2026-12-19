import CoreGraphics
import Foundation

// MARK: - Folder Scan Models

public struct ScannedImageEntry: Hashable, Sendable {
    public let url: URL
    public let fileSize: Int64
    public let modifiedDate: Date?
    public let isTopLevel: Bool
    public let relativePath: String

    public init(
        url: URL,
        fileSize: Int64,
        modifiedDate: Date?,
        isTopLevel: Bool,
        relativePath: String
    ) {
        self.url = url
        self.fileSize = fileSize
        self.modifiedDate = modifiedDate
        self.isTopLevel = isTopLevel
        self.relativePath = relativePath
    }
}

public enum FolderScanTarget: String, Sendable, Equatable {
    case browser
    case canvas
}

public enum LargeFolderLoadChoice: Equatable, Sendable {
    case loadAll
    case topLevelOnly
    case loadCapped(Int)
    case cancel
}

public struct FolderScanSummary: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let rootURL: URL
    public let targetMode: FolderScanTarget
    public let totalImageCount: Int
    public let topLevelImageCount: Int
    public let subdirectoryCount: Int
    public let totalBytes: Int64
    public let recursiveEntries: [ScannedImageEntry]
    public let topLevelEntries: [ScannedImageEntry]
    public let selectFileURL: URL?
    public let switchMode: Bool
    public let canvasWorldPoint: CGPoint?
    public let autoFitCanvas: Bool
    public let showFeedback: Bool

    public init(
        id: UUID = UUID(),
        rootURL: URL,
        targetMode: FolderScanTarget,
        totalImageCount: Int,
        topLevelImageCount: Int,
        subdirectoryCount: Int,
        totalBytes: Int64,
        recursiveEntries: [ScannedImageEntry],
        topLevelEntries: [ScannedImageEntry],
        selectFileURL: URL? = nil,
        switchMode: Bool = true,
        canvasWorldPoint: CGPoint? = nil,
        autoFitCanvas: Bool = false,
        showFeedback: Bool = false
    ) {
        self.id = id
        self.rootURL = rootURL
        self.targetMode = targetMode
        self.totalImageCount = totalImageCount
        self.topLevelImageCount = topLevelImageCount
        self.subdirectoryCount = subdirectoryCount
        self.totalBytes = totalBytes
        self.recursiveEntries = recursiveEntries
        self.topLevelEntries = topLevelEntries
        self.selectFileURL = selectFileURL
        self.switchMode = switchMode
        self.canvasWorldPoint = canvasWorldPoint
        self.autoFitCanvas = autoFitCanvas
        self.showFeedback = showFeedback
    }

    public var formattedTotalSize: String {
        ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }

    public var hasSubdirectories: Bool {
        subdirectoryCount > 0 && topLevelImageCount < totalImageCount
    }

    public var recommendedCap: Int {
        switch targetMode {
        case .browser: return FolderScannerService.browserCountThreshold
        case .canvas: return FolderScannerService.canvasCountThreshold
        }
    }

    public var exceedsThreshold: Bool {
        switch targetMode {
        case .browser:
            return totalImageCount > FolderScannerService.browserCountThreshold
                || totalBytes > FolderScannerService.browserBytesThreshold
        case .canvas:
            return totalImageCount > FolderScannerService.canvasCountThreshold
                || totalBytes > FolderScannerService.canvasBytesThreshold
        }
    }
}

// MARK: - Recursive Subdirectory Scanner Service

/// Performs lightweight metadata-only recursive directory scans (zero pixel decoding) to guard against
/// massive folders while enabling seamless nested directory browsing and canvas imports.
public final class FolderScannerService: @unchecked Sendable {
    public static let shared = FolderScannerService()

    /// Browser mode large-folder guard thresholds (500 images or 2 GB).
    public static let browserCountThreshold: Int = 500
    public static let browserBytesThreshold: Int64 = 2_000_000_000

    /// Canvas mode large-folder guard thresholds (60 images or 500 MB).
    public static let canvasCountThreshold: Int = 60
    public static let canvasBytesThreshold: Int64 = 500_000_000

    public init() {}

    /// Recursively scans `rootURL` for supported image files (skipping hidden files and macOS bundles/packages)
    /// without decoding any image pixels.
    public func scanFolder(
        at rootURL: URL,
        targetMode: FolderScanTarget,
        selectFileURL: URL? = nil,
        switchMode: Bool = true,
        canvasWorldPoint: CGPoint? = nil,
        autoFitCanvas: Bool = false,
        showFeedback: Bool = false
    ) -> FolderScanSummary {
        let fm = FileManager.default
        let standardizedRoot = rootURL.standardizedFileURL
        let rootPathWithSlash = standardizedRoot.path.hasSuffix("/")
            ? standardizedRoot.path
            : standardizedRoot.path + "/"

        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .isRegularFileKey,
            .isPackageKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]
        let keySet = Set(keys)

        guard let enumerator = fm.enumerator(
            at: standardizedRoot,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return FolderScanSummary(
                rootURL: standardizedRoot,
                targetMode: targetMode,
                totalImageCount: 0,
                topLevelImageCount: 0,
                subdirectoryCount: 0,
                totalBytes: 0,
                recursiveEntries: [],
                topLevelEntries: [],
                selectFileURL: selectFileURL,
                switchMode: switchMode,
                canvasWorldPoint: canvasWorldPoint,
                autoFitCanvas: autoFitCanvas,
                showFeedback: showFeedback
            )
        }

        var recursive: [ScannedImageEntry] = []
        var topLevel: [ScannedImageEntry] = []
        var subdirectoryCount = 0
        var totalBytes: Int64 = 0

        for case let itemURL as URL in enumerator {
            if Task.isCancelled { break }
            let values = try? itemURL.resourceValues(forKeys: keySet)
            if values?.isDirectory == true {
                if values?.isPackage == true {
                    enumerator.skipDescendants()
                } else {
                    subdirectoryCount += 1
                }
                continue
            }

            guard MediaItem.isSupportedImage(url: itemURL) else { continue }

            let standardizedItem = itemURL.standardizedFileURL
            let relPath: String
            if standardizedItem.path.hasPrefix(rootPathWithSlash) {
                relPath = String(standardizedItem.path.dropFirst(rootPathWithSlash.count))
            } else {
                relPath = standardizedItem.lastPathComponent
            }

            let isTop = !relPath.contains("/")
            let size = Int64(values?.fileSize ?? 0)
            let modDate = values?.contentModificationDate

            let entry = ScannedImageEntry(
                url: standardizedItem,
                fileSize: size,
                modifiedDate: modDate,
                isTopLevel: isTop,
                relativePath: relPath
            )
            recursive.append(entry)
            if isTop {
                topLevel.append(entry)
            }
            totalBytes += size
        }

        recursive.sort { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
        topLevel.sort { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }

        return FolderScanSummary(
            rootURL: standardizedRoot,
            targetMode: targetMode,
            totalImageCount: recursive.count,
            topLevelImageCount: topLevel.count,
            subdirectoryCount: subdirectoryCount,
            totalBytes: totalBytes,
            recursiveEntries: recursive,
            topLevelEntries: topLevel,
            selectFileURL: selectFileURL,
            switchMode: switchMode,
            canvasWorldPoint: canvasWorldPoint,
            autoFitCanvas: autoFitCanvas,
            showFeedback: showFeedback
        )
    }

    /// Scans only top-level image entries of `rootURL` (fast path when opening a single image from Finder).
    public func scanTopLevelOnly(at rootURL: URL) -> [ScannedImageEntry] {
        let fm = FileManager.default
        let standardizedRoot = rootURL.standardizedFileURL
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isHiddenKey]
        let keySet = Set(keys)

        let rawURLs = (try? fm.contentsOfDirectory(
            at: standardizedRoot,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )) ?? []

        var entries: [ScannedImageEntry] = []
        entries.reserveCapacity(rawURLs.count)

        for fileURL in rawURLs where MediaItem.isSupportedImage(url: fileURL) {
            let values = try? fileURL.resourceValues(forKeys: keySet)
            entries.append(
                ScannedImageEntry(
                    url: fileURL.standardizedFileURL,
                    fileSize: Int64(values?.fileSize ?? 0),
                    modifiedDate: values?.contentModificationDate,
                    isTopLevel: true,
                    relativePath: fileURL.lastPathComponent
                )
            )
        }
        entries.sort { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
        return entries
    }
}
