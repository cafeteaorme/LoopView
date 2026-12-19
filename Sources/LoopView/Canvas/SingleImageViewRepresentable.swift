import AppKit
import SwiftUI

/// SwiftUI wrapper bridging `SingleImageNSView` with `AppStore`, active `MediaItem`,
/// active-workspace sleep control, and optional full-viewport Lightbox Preview Mode.
public struct SingleImageViewRepresentable: NSViewRepresentable {
    @ObservedObject private var store: AppStore
    private let item: MediaItem?
    public var isActive: Bool
    public var isPreviewLightbox: Bool
    public var onPointerActivity: (() -> Void)?

    public init(
        store: AppStore,
        item: MediaItem?,
        isActive: Bool = true,
        isPreviewLightbox: Bool = false,
        onPointerActivity: (() -> Void)? = nil
    ) {
        self.store = store
        self.item = item
        self.isActive = isActive
        self.isPreviewLightbox = isPreviewLightbox
        self.onPointerActivity = onPointerActivity
    }

    public func makeNSView(context: Context) -> SingleImageNSView {
        let view = SingleImageNSView(store: store)
        view.isPreviewLightbox = isPreviewLightbox
        view.onPointerActivity = onPointerActivity
        view.setActiveMode(isActive)
        if isActive {
            view.syncFromStore(store, item: item)
        }
        return view
    }

    public func updateNSView(_ nsView: SingleImageNSView, context: Context) {
        nsView.isPreviewLightbox = isPreviewLightbox
        nsView.onPointerActivity = onPointerActivity
        nsView.setActiveMode(isActive)
        if isActive {
            nsView.syncFromStore(store, item: item)
        }
    }
}
