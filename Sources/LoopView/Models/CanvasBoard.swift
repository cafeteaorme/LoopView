import CoreGraphics
import Foundation

// MARK: - Canvas Item

public struct CanvasItem: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var source: MediaSource
    public var displayName: String
    /// Top-left X in world coordinates.
    public var x: Double
    /// Top-left Y in world coordinates.
    public var y: Double
    /// Current rendered width in world coordinates.
    public var width: Double
    /// Current rendered height in world coordinates.
    public var height: Double
    /// Natural image pixel width (used for aspect reset & normalization).
    public var naturalWidth: Double
    /// Natural image pixel height.
    public var naturalHeight: Double
    /// Cached file size in bytes so Inspector never performs sync disk I/O during SwiftUI body evaluation.
    public var fileSize: Int64
    /// Clockwise rotation in degrees around item center.
    public var rotationDegrees: Double
    public var flipHorizontal: Bool
    public var flipVertical: Bool
    public var zIndex: Int
    public var opacity: Double
    public var isLocked: Bool
    /// Optional PNG/JPEG base64 data for self-contained portable `.looop` boards.
    public var embeddedImageBase64: String?
    /// Optional macOS bookmark data encoded as base64 for resilient file resolution.
    public var bookmarkDataBase64: String?

    public init(
        id: UUID = UUID(),
        source: MediaSource,
        displayName: String? = nil,
        x: Double = 0,
        y: Double = 0,
        width: Double = 360,
        height: Double = 270,
        naturalWidth: Double = 360,
        naturalHeight: Double = 270,
        fileSize: Int64 = 0,
        rotationDegrees: Double = 0,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false,
        zIndex: Int = 0,
        opacity: Double = 1.0,
        isLocked: Bool = false,
        embeddedImageBase64: String? = nil,
        bookmarkDataBase64: String? = nil
    ) {
        self.id = id
        self.source = source
        self.displayName = displayName ?? source.displayName
        self.x = x
        self.y = y
        self.width = max(width, 20)
        self.height = max(height, 20)
        self.naturalWidth = max(naturalWidth, 1)
        self.naturalHeight = max(naturalHeight, 1)
        self.fileSize = max(fileSize, 0)
        self.rotationDegrees = rotationDegrees
        self.flipHorizontal = flipHorizontal
        self.flipVertical = flipVertical
        self.zIndex = zIndex
        self.opacity = min(max(opacity, 0.05), 1.0)
        self.isLocked = isLocked
        self.embeddedImageBase64 = embeddedImageBase64
        self.bookmarkDataBase64 = bookmarkDataBase64
    }

    private enum CodingKeys: String, CodingKey {
        case id, source, displayName, x, y, width, height, naturalWidth, naturalHeight
        case fileSize, rotationDegrees, flipHorizontal, flipVertical, zIndex, opacity, isLocked
        case embeddedImageBase64, bookmarkDataBase64
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.source = try c.decode(MediaSource.self, forKey: .source)
        self.displayName = try c.decode(String.self, forKey: .displayName)
        self.x = try c.decode(Double.self, forKey: .x)
        self.y = try c.decode(Double.self, forKey: .y)
        self.width = max(try c.decode(Double.self, forKey: .width), 20)
        self.height = max(try c.decode(Double.self, forKey: .height), 20)
        self.naturalWidth = max(try c.decode(Double.self, forKey: .naturalWidth), 1)
        self.naturalHeight = max(try c.decode(Double.self, forKey: .naturalHeight), 1)
        self.fileSize = max(try c.decodeIfPresent(Int64.self, forKey: .fileSize) ?? 0, 0)
        self.rotationDegrees = try c.decodeIfPresent(Double.self, forKey: .rotationDegrees) ?? 0
        self.flipHorizontal = try c.decodeIfPresent(Bool.self, forKey: .flipHorizontal) ?? false
        self.flipVertical = try c.decodeIfPresent(Bool.self, forKey: .flipVertical) ?? false
        self.zIndex = try c.decodeIfPresent(Int.self, forKey: .zIndex) ?? 0
        self.opacity = min(max(try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1.0, 0.05), 1.0)
        self.isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        self.embeddedImageBase64 = try c.decodeIfPresent(String.self, forKey: .embeddedImageBase64)
        self.bookmarkDataBase64 = try c.decodeIfPresent(String.self, forKey: .bookmarkDataBase64)
    }

    public var position: CGPoint {
        get { CGPoint(x: x, y: y) }
        set {
            x = Double(newValue.x)
            y = Double(newValue.y)
        }
    }

    public var size: CGSize {
        get { CGSize(width: width, height: height) }
        set {
            width = max(Double(newValue.width), 20)
            height = max(Double(newValue.height), 20)
        }
    }

    public var frame: CGRect {
        get { CGRect(x: x, y: y, width: width, height: height) }
        set {
            x = Double(newValue.origin.x)
            y = Double(newValue.origin.y)
            width = max(Double(newValue.size.width), 20)
            height = max(Double(newValue.size.height), 20)
        }
    }

    public var center: CGPoint {
        get { CGPoint(x: x + width * 0.5, y: y + height * 0.5) }
        set {
            x = Double(newValue.x) - width * 0.5
            y = Double(newValue.y) - height * 0.5
        }
    }

    public var aspectRatio: Double {
        guard naturalHeight > 0 else { return max(width / max(height, 1), 0.1) }
        return naturalWidth / naturalHeight
    }
}

// MARK: - Canvas Viewport State

public struct CanvasViewportState: Codable, Hashable, Sendable {
    public var offsetX: Double
    public var offsetY: Double
    public var zoom: Double

    public init(offsetX: Double = 0, offsetY: Double = 0, zoom: Double = 1.0) {
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.zoom = min(max(zoom, 0.05), 32.0)
    }

    public var offset: CGPoint {
        get { CGPoint(x: offsetX, y: offsetY) }
        set {
            offsetX = Double(newValue.x)
            offsetY = Double(newValue.y)
        }
    }
}

// MARK: - Canvas Board Document (.looop)

public struct CanvasBoardDocument: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var updatedAt: Date
    public var viewport: CanvasViewportState
    public var items: [CanvasItem]

    public init(
        schemaVersion: Int = CanvasBoardDocument.currentSchemaVersion,
        id: UUID = UUID(),
        name: String = "Untitled Board",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        viewport: CanvasViewportState = CanvasViewportState(),
        items: [CanvasItem] = []
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.viewport = viewport
        self.items = items
    }

    public var boundingRect: CGRect? {
        guard !items.isEmpty else { return nil }
        var minX = Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude
        for item in items {
            minX = min(minX, item.x)
            minY = min(minY, item.y)
            maxX = max(maxX, item.x + item.width)
            maxY = max(maxY, item.y + item.height)
        }
        return CGRect(x: minX, y: minY, width: max(maxX - minX, 1), height: max(maxY - minY, 1))
    }
}

// MARK: - Canvas Layout Operations

public enum CanvasAlignAxis: String, CaseIterable, Sendable {
    case left
    case centerHorizontal
    case right
    case top
    case centerVertical
    case bottom
}

public enum CanvasNormalizeMode: String, CaseIterable, Sendable {
    case width
    case height
    case area
}
