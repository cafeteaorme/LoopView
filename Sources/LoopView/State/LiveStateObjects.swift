import Combine
import Foundation

// MARK: - High-Frequency HUD State (Decoupled from AppStore.objectWillChange)

/// Holds rapidly changing HUD properties (live zoom readouts, import/loading pills, toast notifications)
/// so zoom/pan gestures and transient status banners re-render only small leaf HUD views rather than the whole window.
@MainActor
public final class LiveHUDState: ObservableObject {
    @Published public var canvasZoomPercent: Int = 100
    @Published public var compareZoomPercent: Int = 100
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
