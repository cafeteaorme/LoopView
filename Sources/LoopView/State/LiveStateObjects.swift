import Combine
import Foundation

// MARK: - Preview Review Flash Badge (v1.6.0)

public struct PreviewReviewFlash: Equatable, Sendable {
    public let id: UUID
    public let symbolName: String
    public let labelKey: String
    public let accentHex: String
    public let starCount: Int?

    public init(
        id: UUID = UUID(),
        symbolName: String,
        labelKey: String,
        accentHex: String,
        starCount: Int? = nil
    ) {
        self.id = id
        self.symbolName = symbolName
        self.labelKey = labelKey
        self.accentHex = accentHex
        self.starCount = starCount
    }
}

// MARK: - High-Frequency HUD State (Decoupled from AppStore.objectWillChange)

/// Holds rapidly changing HUD properties (live zoom readouts, import/loading pills, toast notifications,
/// and Preview Mode live zoom/flash badges) so high-frequency updates re-render only lean leaf views.
@MainActor
public final class LiveHUDState: ObservableObject {
    @Published public var canvasZoomPercent: Int = 100
    @Published public var compareZoomPercent: Int = 100
    @Published public var previewZoomPercent: Int = 100
    @Published public var previewReviewFlash: PreviewReviewFlash?
    // Animated GIF/APNG/WebP playback HUD state (v2.0.0)
    @Published public var animationFrameIndex: Int = 0
    @Published public var animationFrameCount: Int = 0
    @Published public var animationIsPlaying: Bool = true
    @Published public var animationSpeed: Double = 1.0
    @Published public var isCanvasImporting: Bool = false
    @Published public var loadingMessage: String?
    @Published public var toastMessage: String?
    @Published public var toastCanUndo: Bool = false
    @Published public var toastUndoLabel: String?
    public var toastUndoAction: (() -> Void)?

    public init() {}
}

// MARK: - High-Frequency Inspector Live State (Decoupled from AppStore.objectWillChange)

/// Holds rapidly changing Inspector values (eyedropper cursor color, async EXIF metadata, RGB histogram)
/// so hovering the eyedropper or resolving metadata updates only the Inspector without invalidating Browser/Canvas views.
@MainActor
public final class InspectorLiveState: ObservableObject {
    @Published public var pickedColor: PickedColor?
    @Published public var activeMetadata: ImageMetadata?
    @Published public var activeHistogram: ImageHistogram = .empty

    public var pickedColorHex: String? {
        pickedColor?.hexString
    }

    public init() {}
}
