import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Media Source

public enum MediaSource: Hashable, Codable, Sendable {
    case file(URL)
    case archiveEntry(archiveURL: URL, entryPath: String)

    public var displayName: String {
        switch self {
        case .file(let url):
            return url.lastPathComponent
        case .archiveEntry(_, let entryPath):
            return (entryPath as NSString).lastPathComponent
        }
    }

    public var fileExtension: String {
        switch self {
        case .file(let url):
            return url.pathExtension.lowercased()
        case .archiveEntry(_, let entryPath):
            return (entryPath as NSString).pathExtension.lowercased()
        }
    }

    public var canonicalKey: String {
        switch self {
        case .file(let url):
            return url.standardizedFileURL.path
        case .archiveEntry(let archiveURL, let entryPath):
            return "\(archiveURL.standardizedFileURL.path)#\(entryPath)"
        }
    }

    public var fileURL: URL? {
        switch self {
        case .file(let url):
            return url
        case .archiveEntry:
            return nil
        }
    }

    public var archiveContainerURL: URL? {
        switch self {
        case .file:
            return nil
        case .archiveEntry(let archiveURL, _):
            return archiveURL
        }
    }

    public var isArchiveEntry: Bool {
        if case .archiveEntry = self { return true }
        return false
    }
}

// MARK: - Review Status & Color Tag

public enum ReviewStatus: String, CaseIterable, Codable, Sendable, Identifiable {
    case none
    case approved
    case maybe
    case rejected

    public var id: String { rawValue }

    public var sfSymbolName: String {
        switch self {
        case .none: return "circle.dashed"
        case .approved: return "checkmark.circle.fill"
        case .maybe: return "questionmark.circle.fill"
        case .rejected: return "xmark.circle.fill"
        }
    }

    public var localizationKey: String {
        "review.status.\(rawValue)"
    }
}

public enum ColorTag: String, CaseIterable, Codable, Sendable, Identifiable {
    case none
    case red
    case orange
    case yellow
    case green
    case blue
    case purple

    public var id: String { rawValue }

    public var localizationKey: String {
        "review.tag.\(rawValue)"
    }

    public var hexColor: String? {
        switch self {
        case .none: return nil
        case .red: return "#FF453A"
        case .orange: return "#FF9F0A"
        case .yellow: return "#FFD60A"
        case .green: return "#30D158"
        case .blue: return "#0A84FF"
        case .purple: return "#BF5AF2"
        }
    }

    public var nsColor: NSColor? {
        switch self {
        case .none: return nil
        case .red: return NSColor(srgbRed: 1.0, green: 0.271, blue: 0.227, alpha: 1.0)
        case .orange: return NSColor(srgbRed: 1.0, green: 0.624, blue: 0.039, alpha: 1.0)
        case .yellow: return NSColor(srgbRed: 1.0, green: 0.839, blue: 0.039, alpha: 1.0)
        case .green: return NSColor(srgbRed: 0.188, green: 0.820, blue: 0.345, alpha: 1.0)
        case .blue: return NSColor(srgbRed: 0.039, green: 0.518, blue: 1.0, alpha: 1.0)
        case .purple: return NSColor(srgbRed: 0.749, green: 0.353, blue: 0.949, alpha: 1.0)
        }
    }
}

public struct ReviewMetadata: Codable, Hashable, Sendable {
    public var status: ReviewStatus
    public var rating: Int
    public var colorTag: ColorTag
    public var updatedAt: Date

    public init(
        status: ReviewStatus = .none,
        rating: Int = 0,
        colorTag: ColorTag = .none,
        updatedAt: Date = Date()
    ) {
        self.status = status
        self.rating = min(max(rating, 0), 5)
        self.colorTag = colorTag
        self.updatedAt = updatedAt
    }

    public var isEmpty: Bool {
        status == .none && rating == 0 && colorTag == .none
    }
}

// MARK: - Histogram & Image Metadata

public struct ImageHistogram: Hashable, Sendable {
    public let red: [Int]
    public let green: [Int]
    public let blue: [Int]
    public let luminance: [Int]
    public let maxCount: Int

    public init(red: [Int], green: [Int], blue: [Int], luminance: [Int]) {
        self.red = red
        self.green = green
        self.blue = blue
        self.luminance = luminance
        self.maxCount = max(
            red.max() ?? 0,
            max(green.max() ?? 0, max(blue.max() ?? 0, luminance.max() ?? 0))
        )
    }

    public static let empty = ImageHistogram(
        red: Array(repeating: 0, count: 256),
        green: Array(repeating: 0, count: 256),
        blue: Array(repeating: 0, count: 256),
        luminance: Array(repeating: 0, count: 256)
    )

    public var isEmpty: Bool {
        maxCount == 0
    }
}

public struct ImageMetadata: Hashable, Sendable {
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var fileSize: Int64
    public var format: String
    public var colorSpace: String?
    public var bitDepth: Int?
    public var dpi: Int?
    public var cameraMake: String?
    public var cameraModel: String?
    public var lensModel: String?
    public var iso: Int?
    public var aperture: Double?
    public var shutterSpeed: String?
    public var focalLength: Double?
    public var dateTaken: Date?

    public init(
        pixelWidth: Int = 0,
        pixelHeight: Int = 0,
        fileSize: Int64 = 0,
        format: String = "",
        colorSpace: String? = nil,
        bitDepth: Int? = nil,
        dpi: Int? = nil,
        cameraMake: String? = nil,
        cameraModel: String? = nil,
        lensModel: String? = nil,
        iso: Int? = nil,
        aperture: Double? = nil,
        shutterSpeed: String? = nil,
        focalLength: Double? = nil,
        dateTaken: Date? = nil
    ) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.fileSize = fileSize
        self.format = format
        self.colorSpace = colorSpace
        self.bitDepth = bitDepth
        self.dpi = dpi
        self.cameraMake = cameraMake
        self.cameraModel = cameraModel
        self.lensModel = lensModel
        self.iso = iso
        self.aperture = aperture
        self.shutterSpeed = shutterSpeed
        self.focalLength = focalLength
        self.dateTaken = dateTaken
    }

    public var megapixels: Double {
        Double(pixelWidth * pixelHeight) / 1_000_000.0
    }

    public var dimensionsText: String {
        guard pixelWidth > 0, pixelHeight > 0 else { return "-" }
        return "\(pixelWidth) × \(pixelHeight)"
    }

    public var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    public var formattedCamera: String? {
        let parts = [cameraMake, cameraModel]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        if parts.count == 2, parts[1].lowercased().hasPrefix(parts[0].lowercased()) {
            return parts[1]
        }
        return parts.joined(separator: " ")
    }
}

// MARK: - Media Item

public struct MediaItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let source: MediaSource
    public let name: String
    public let fileExtension: String
    public let fileSize: Int64
    public let modifiedDate: Date?
    public var pixelSize: CGSize?
    public var review: ReviewMetadata

    public init(
        source: MediaSource,
        name: String? = nil,
        fileSize: Int64 = 0,
        modifiedDate: Date? = nil,
        pixelSize: CGSize? = nil,
        review: ReviewMetadata = ReviewMetadata()
    ) {
        self.id = source.canonicalKey
        self.source = source
        self.name = name ?? source.displayName
        self.fileExtension = source.fileExtension
        self.fileSize = fileSize
        self.modifiedDate = modifiedDate
        self.pixelSize = pixelSize
        self.review = review
    }

    public static func == (lhs: MediaItem, rhs: MediaItem) -> Bool {
        lhs.id == rhs.id &&
        lhs.source == rhs.source &&
        lhs.name == rhs.name &&
        lhs.fileExtension == rhs.fileExtension &&
        lhs.fileSize == rhs.fileSize &&
        lhs.modifiedDate == rhs.modifiedDate &&
        lhs.pixelSize?.width == rhs.pixelSize?.width &&
        lhs.pixelSize?.height == rhs.pixelSize?.height &&
        lhs.review == rhs.review
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(review)
    }

    public var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    public static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "jfif", "jpe", "heic", "heif", "heics",
        "webp", "tiff", "tif", "gif", "bmp", "avif", "jp2", "jxl",
        "exr", "tga", "ico", "icns", "svg", "psd",
        "dng", "raw", "cr2", "cr3", "nef", "nrw", "arw", "raf", "orf",
        "rw2", "pef", "srw", "3fr", "pbm", "pgm", "ppm", "dds"
    ]

    private static let excludedVectorDocExtensions: Set<String> = [
        "pdf", "eps", "ps", "ai"
    ]

    private static let imageIOSupportedUTIs: Set<String> = {
        guard let list = CGImageSourceCopyTypeIdentifiers() as? [String] else {
            return []
        }
        return Set(list)
    }()

    public static let supportedArchiveExtensions: Set<String> = [
        "zip", "cbz"
    ]

    public static let boardFileExtension: String = "looop"

    public static func isSupportedImage(url: URL) -> Bool {
        isSupportedImage(extension: url.pathExtension)
    }

    public static func isSupportedImage(path: String) -> Bool {
        isSupportedImage(extension: (path as NSString).pathExtension)
    }

    public static func isSupportedImage(extension rawExt: String) -> Bool {
        let ext = rawExt.lowercased()
        guard !ext.isEmpty, !excludedVectorDocExtensions.contains(ext) else { return false }
        if supportedImageExtensions.contains(ext) {
            return true
        }
        if let utType = UTType(filenameExtension: ext) {
            if imageIOSupportedUTIs.contains(utType.identifier) {
                return true
            }
            if utType.conforms(to: .image) && !utType.conforms(to: .pdf) {
                return true
            }
        }
        return false
    }

    public static func isSupportedArchive(url: URL) -> Bool {
        supportedArchiveExtensions.contains(url.pathExtension.lowercased())
    }

    public static func isBoardFile(url: URL) -> Bool {
        url.pathExtension.lowercased() == boardFileExtension
    }
}

// MARK: - Picked Color

public struct PickedColor: Equatable, Hashable, Sendable {
    public let r: Int
    public let g: Int
    public let b: Int
    public let a: Int

    public init(r: Int, g: Int, b: Int, a: Int = 255) {
        self.r = min(max(r, 0), 255)
        self.g = min(max(g, 0), 255)
        self.b = min(max(b, 0), 255)
        self.a = min(max(a, 0), 255)
    }

    public var hexString: String {
        String(format: "#%02X%02X%02X", r, g, b)
    }

    public var rgbString: String {
        "RGB(\(r), \(g), \(b))"
    }

    public var nsColor: NSColor {
        NSColor(
            srgbRed: CGFloat(r) / 255.0,
            green: CGFloat(g) / 255.0,
            blue: CGFloat(b) / 255.0,
            alpha: CGFloat(a) / 255.0
        )
    }
}

// MARK: - Browser Filter & Sort

public enum BrowserColorFilter: String, CaseIterable, Identifiable, Codable, Sendable {
    case all
    case none
    case red
    case orange
    case yellow
    case green
    case blue
    case purple

    public var id: String { rawValue }

    public var localizationKey: String {
        "filter.color.\(rawValue)"
    }

    /// Returns `nil` for `.all` (no color filter), `.none` for strictly untagged items, or the specific `ColorTag`.
    public var colorTag: ColorTag? {
        switch self {
        case .all: return nil
        case .none: return ColorTag.none
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .blue: return .blue
        case .purple: return .purple
        }
    }

    public var hexColor: String? {
        colorTag?.hexColor
    }

    public var nsColor: NSColor? {
        colorTag?.nsColor
    }

    public init(legacyTag: ColorTag) {
        switch legacyTag {
        case .none: self = .all
        case .red: self = .red
        case .orange: self = .orange
        case .yellow: self = .yellow
        case .green: self = .green
        case .blue: self = .blue
        case .purple: self = .purple
        }
    }
}

public enum BrowserFilterStatus: String, CaseIterable, Identifiable, Sendable {
    case all
    case approved
    case maybe
    case rejected
    case unreviewed

    public var id: String { rawValue }

    public var localizationKey: String {
        "filter.status.\(rawValue)"
    }

    public var sfSymbolName: String {
        switch self {
        case .all: return "photo.on.rectangle.angled"
        case .approved: return "checkmark.circle.fill"
        case .maybe: return "questionmark.circle.fill"
        case .rejected: return "xmark.circle.fill"
        case .unreviewed: return "circle.dashed"
        }
    }
}

public enum BrowserSortOrder: String, CaseIterable, Identifiable, Sendable {
    case nameAsc
    case nameDesc
    case dateDesc
    case dateAsc
    case sizeDesc
    case ratingDesc

    public var id: String { rawValue }

    public var localizationKey: String {
        "sort.\(rawValue)"
    }
}
