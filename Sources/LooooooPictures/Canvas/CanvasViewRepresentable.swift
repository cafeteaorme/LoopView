import AppKit
import SwiftUI

/// SwiftUI wrapper bridging `CanvasNSView` with `AppStore`.
public struct CanvasViewRepresentable: NSViewRepresentable {
    @ObservedObject private var store: AppStore

    public init(store: AppStore) {
        self.store = store
    }

    public func makeNSView(context: Context) -> CanvasNSView {
        let view = CanvasNSView(store: store)
        view.syncFromStore(store)
        return view
    }

    public func updateNSView(_ nsView: CanvasNSView, context: Context) {
        nsView.syncFromStore(store)
    }
}
