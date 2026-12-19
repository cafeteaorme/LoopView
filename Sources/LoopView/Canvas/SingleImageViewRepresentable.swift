import AppKit
import SwiftUI

/// SwiftUI wrapper bridging `SingleImageNSView` with `AppStore` and the active `MediaItem`.
public struct SingleImageViewRepresentable: NSViewRepresentable {
    @ObservedObject private var store: AppStore
    private let item: MediaItem?

    public init(store: AppStore, item: MediaItem?) {
        self.store = store
        self.item = item
    }

    public func makeNSView(context: Context) -> SingleImageNSView {
        let view = SingleImageNSView(store: store)
        view.syncFromStore(store, item: item)
        return view
    }

    public func updateNSView(_ nsView: SingleImageNSView, context: Context) {
        nsView.syncFromStore(store, item: item)
    }
}
