import AppKit
import SwiftUI

/// SwiftUI wrapper bridging `SingleImageNSView` with `AppStore`, active `MediaItem`, and active-workspace sleep control.
public struct SingleImageViewRepresentable: NSViewRepresentable {
    @ObservedObject private var store: AppStore
    private let item: MediaItem?
    public var isActive: Bool

    public init(store: AppStore, item: MediaItem?, isActive: Bool = true) {
        self.store = store
        self.item = item
        self.isActive = isActive
    }

    public func makeNSView(context: Context) -> SingleImageNSView {
        let view = SingleImageNSView(store: store)
        view.setActiveMode(isActive)
        if isActive {
            view.syncFromStore(store, item: item)
        }
        return view
    }

    public func updateNSView(_ nsView: SingleImageNSView, context: Context) {
        nsView.setActiveMode(isActive)
        if isActive {
            nsView.syncFromStore(store, item: item)
        }
    }
}
