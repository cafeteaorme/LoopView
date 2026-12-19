import AppKit
import SwiftUI

/// SwiftUI wrapper bridging `CompareViewportNSView` with `AppStore` and active-workspace sleep control.
public struct CompareViewRepresentable: NSViewRepresentable {
    @ObservedObject private var store: AppStore
    public var isActive: Bool

    public init(store: AppStore, isActive: Bool = true) {
        self.store = store
        self.isActive = isActive
    }

    public func makeNSView(context: Context) -> CompareViewportNSView {
        let view = CompareViewportNSView(store: store)
        view.setActiveMode(isActive)
        if isActive {
            view.syncFromStore(store)
        }
        return view
    }

    public func updateNSView(_ nsView: CompareViewportNSView, context: Context) {
        nsView.setActiveMode(isActive)
        if isActive {
            nsView.syncFromStore(store)
        }
    }
}
