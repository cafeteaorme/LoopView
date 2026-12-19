import AppKit
import SwiftUI

/// SwiftUI wrapper bridging `CompareViewportNSView` with `AppStore`.
public struct CompareViewRepresentable: NSViewRepresentable {
    @ObservedObject private var store: AppStore

    public init(store: AppStore) {
        self.store = store
    }

    public func makeNSView(context: Context) -> CompareViewportNSView {
        let view = CompareViewportNSView(store: store)
        view.syncFromStore(store)
        return view
    }

    public func updateNSView(_ nsView: CompareViewportNSView, context: Context) {
        nsView.syncFromStore(store)
    }
}
