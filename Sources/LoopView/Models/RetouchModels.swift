import CoreGraphics
import Foundation

// MARK: - Retouch Strength

public enum RetouchStrength: String, CaseIterable, Identifiable, Codable, Sendable {
    case subtle
    case standard
    case vivid

    public var id: String { rawValue }

    public var multiplier: Double {
        switch self {
        case .subtle: return 0.6
        case .standard: return 1.0
        case .vivid: return 1.4
        }
    }

    public var localizationKey: String {
        "retouch.strength.\(rawValue)"
    }
}

// MARK: - Color Adjustments (8-Slider Hue-Preserving Pipeline)

public struct ColorAdjustments: Codable, Equatable, Hashable, Sendable {
    public var brightness: Double   // -100 ... 100
    public var contrast: Double     // -100 ... 100
    public var highlights: Double   // -100 ... 100
    public var shadows: Double      // -100 ... 100
    public var whites: Double       // -100 ... 100
    public var blacks: Double       // -100 ... 100
    public var vibrance: Double     // -100 ... 100
    public var sharpness: Double    //    0 ... 100

    public init(
        brightness: Double = 0,
        contrast: Double = 0,
        highlights: Double = 0,
        shadows: Double = 0,
        whites: Double = 0,
        blacks: Double = 0,
        vibrance: Double = 0,
        sharpness: Double = 0
    ) {
        self.brightness = Self.clamp(brightness, min: -100, max: 100)
        self.contrast = Self.clamp(contrast, min: -100, max: 100)
        self.highlights = Self.clamp(highlights, min: -100, max: 100)
        self.shadows = Self.clamp(shadows, min: -100, max: 100)
        self.whites = Self.clamp(whites, min: -100, max: 100)
        self.blacks = Self.clamp(blacks, min: -100, max: 100)
        self.vibrance = Self.clamp(vibrance, min: -100, max: 100)
        self.sharpness = Self.clamp(sharpness, min: 0, max: 100)
    }

    public static let neutral = ColorAdjustments()

    /// Clean, balanced tone & clarity preset tuned for AI illustrations (reduces washed highlights, boosts crisp linework).
    public static let illustrationPolish = ColorAdjustments(
        brightness: -6,
        contrast: 12,
        highlights: 14,
        shadows: 8,
        whites: -10,
        blacks: 2,
        vibrance: 16,
        sharpness: 38
    )

    /// High-clarity pop preset for vibrant anime/cel-shaded illustrations.
    public static let vividPop = ColorAdjustments(
        brightness: 2,
        contrast: 18,
        highlights: 10,
        shadows: 14,
        whites: -6,
        blacks: -4,
        vibrance: 28,
        sharpness: 46
    )

    /// Airy low-contrast pastel look with lifted shadows and soft whites.
    public static let softPastel = ColorAdjustments(
        brightness: 8,
        contrast: -8,
        highlights: -10,
        shadows: 22,
        whites: -14,
        blacks: 10,
        vibrance: 10,
        sharpness: 18
    )

    public var isNeutral: Bool {
        abs(brightness) < 0.001 &&
        abs(contrast) < 0.001 &&
        abs(highlights) < 0.001 &&
        abs(shadows) < 0.001 &&
        abs(whites) < 0.001 &&
        abs(blacks) < 0.001 &&
        abs(vibrance) < 0.001 &&
        abs(sharpness) < 0.001
    }

    public func scaled(by strength: RetouchStrength) -> ColorAdjustments {
        let m = strength.multiplier
        return ColorAdjustments(
            brightness: brightness * m,
            contrast: contrast * m,
            highlights: highlights * m,
            shadows: shadows * m,
            whites: whites * m,
            blacks: blacks * m,
            vibrance: vibrance * m,
            sharpness: sharpness * m
        )
    }

    private static func clamp(_ v: Double, min lo: Double, max hi: Double) -> Double {
        Swift.min(Swift.max(v, lo), hi)
    }
}

// MARK: - Signature / Watermark Overlay Settings

public enum SignatureTintMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case original
    case white
    case black

    public var id: String { rawValue }

    public var localizationKey: String {
        "retouch.signature.tint.\(rawValue)"
    }
}

public struct SignatureOverlaySettings: Codable, Equatable, Hashable, Sendable {
    public var isEnabled: Bool
    public var imagePath: String?
    /// Normalized center position in `[0.0...1.0]` relative to image width/height (top-left origin).
    public var normalizedX: Double
    public var normalizedY: Double
    /// Target overlay width as percentage of image width (`5...60`).
    public var sizePercent: Double
    /// Overlay alpha (`0.1...1.0`).
    public var opacity: Double
    public var tintMode: SignatureTintMode

    public init(
        isEnabled: Bool = false,
        imagePath: String? = nil,
        normalizedX: Double = 0.86,
        normalizedY: Double = 0.90,
        sizePercent: Double = 18.0,
        opacity: Double = 0.92,
        tintMode: SignatureTintMode = .original
    ) {
        self.isEnabled = isEnabled
        self.imagePath = imagePath
        self.normalizedX = min(max(normalizedX, 0.02), 0.98)
        self.normalizedY = min(max(normalizedY, 0.02), 0.98)
        self.sizePercent = min(max(sizePercent, 5.0), 60.0)
        self.opacity = min(max(opacity, 0.1), 1.0)
        self.tintMode = tintMode
    }

    public var imageURL: URL? {
        guard let path = imagePath, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    public var hasActiveOverlay: Bool {
        guard isEnabled, let path = imagePath, !path.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: path)
    }

    /// Computes target draw rect (top-left origin, in pixel coordinates of destination image).
    public func resolvedRect(for imageSize: CGSize, signatureSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, signatureSize.width > 0, signatureSize.height > 0 else {
            return .zero
        }
        let aspect = signatureSize.width / signatureSize.height
        var drawW = imageSize.width * (CGFloat(min(max(sizePercent, 5.0), 60.0)) / 100.0)
        var drawH = drawW / max(aspect, 0.05)

        let maxH = imageSize.height * 0.55
        if drawH > maxH {
            drawH = maxH
            drawW = drawH * aspect
        }
        drawW = max(drawW, 8)
        drawH = max(drawH, 8)

        let cx = CGFloat(min(max(normalizedX, 0.0), 1.0)) * imageSize.width
        let cy = CGFloat(min(max(normalizedY, 0.0), 1.0)) * imageSize.height

        let minX = min(max(cx - drawW * 0.5, 0), max(imageSize.width - drawW, 0))
        let minY = min(max(cy - drawH * 0.5, 0), max(imageSize.height - drawH, 0))
        return CGRect(x: minX, y: minY, width: drawW, height: drawH)
    }
}

// MARK: - Retouch Recipe & Presets

public struct RetouchRecipe: Codable, Equatable, Hashable, Sendable {
    public var adjustments: ColorAdjustments
    public var strength: RetouchStrength
    public var signature: SignatureOverlaySettings

    public init(
        adjustments: ColorAdjustments = .illustrationPolish,
        strength: RetouchStrength = .standard,
        signature: SignatureOverlaySettings = SignatureOverlaySettings()
    ) {
        self.adjustments = adjustments
        self.strength = strength
        self.signature = signature
    }

    public static let neutral = RetouchRecipe(
        adjustments: .neutral,
        strength: .standard,
        signature: SignatureOverlaySettings()
    )

    public var effectiveAdjustments: ColorAdjustments {
        adjustments.scaled(by: strength)
    }

    public var isIdentity: Bool {
        adjustments.isNeutral && !signature.hasActiveOverlay
    }
}

public struct RetouchPreset: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var recipe: RetouchRecipe
    public var isBuiltIn: Bool
    public var localizationKey: String?

    public init(
        id: UUID = UUID(),
        name: String,
        recipe: RetouchRecipe,
        isBuiltIn: Bool = false,
        localizationKey: String? = nil
    ) {
        self.id = id
        self.name = name
        self.recipe = recipe
        self.isBuiltIn = isBuiltIn
        self.localizationKey = localizationKey
    }

    public static let builtInOriginalID = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
    public static let builtInPolishID   = UUID(uuidString: "00000000-0000-0000-0000-000000000102")!
    public static let builtInVividID    = UUID(uuidString: "00000000-0000-0000-0000-000000000103")!
    public static let builtInPastelID   = UUID(uuidString: "00000000-0000-0000-0000-000000000104")!

    public static let builtIns: [RetouchPreset] = [
        RetouchPreset(
            id: builtInOriginalID,
            name: "Original",
            recipe: RetouchRecipe(adjustments: .neutral, strength: .standard),
            isBuiltIn: true,
            localizationKey: "retouch.preset.original"
        ),
        RetouchPreset(
            id: builtInPolishID,
            name: "Illustration Polish",
            recipe: RetouchRecipe(adjustments: .illustrationPolish, strength: .standard),
            isBuiltIn: true,
            localizationKey: "retouch.preset.illustrationPolish"
        ),
        RetouchPreset(
            id: builtInVividID,
            name: "Vivid Pop",
            recipe: RetouchRecipe(adjustments: .vividPop, strength: .standard),
            isBuiltIn: true,
            localizationKey: "retouch.preset.vividPop"
        ),
        RetouchPreset(
            id: builtInPastelID,
            name: "Soft Pastel",
            recipe: RetouchRecipe(adjustments: .softPastel, strength: .standard),
            isBuiltIn: true,
            localizationKey: "retouch.preset.softPastel"
        )
    ]
}

// MARK: - Magic Eraser Brush Stroke (v1.8.0)

/// Resolution-independent brush stroke in normalized `[0...1]` top-left image coordinates.
public struct EraserStroke: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var points: [CGPoint]
    /// Brush diameter expressed as a fraction of image width (`0.005...0.25`).
    public var brushWidthRatio: CGFloat
    /// When `false`, paints green inpaint mask; when `true`, erases painted mask strokes.
    public var isRemoveMask: Bool

    public init(
        id: UUID = UUID(),
        points: [CGPoint] = [],
        brushWidthRatio: CGFloat = 0.04,
        isRemoveMask: Bool = false
    ) {
        self.id = id
        self.points = points
        self.brushWidthRatio = min(max(brushWidthRatio, 0.004), 0.30)
        self.isRemoveMask = isRemoveMask
    }
}

