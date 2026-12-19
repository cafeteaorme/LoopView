import AppKit
import SwiftUI

/// Canvas Mode: Hosts native AppKit `CanvasViewRepresentable` with a sleek floating studio pill toolbar.
public struct CanvasWorkspaceView: View {
    @ObservedObject public var store: AppStore
    @ObservedObject private var l10n: L10n
    @Environment(\.colorScheme) private var scheme

    public init(store: AppStore) {
        self.store = store
        self._l10n = ObservedObject(wrappedValue: store.l10n)
    }

    public var body: some View {
        ZStack {
            CanvasViewRepresentable(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Floating bottom studio pill toolbar
            VStack {
                Spacer()
                floatingPillToolbar
                    .padding(.bottom, 16)
                    .padding(.horizontal, 16)
            }
        }
    }

    private var floatingPillToolbar: some View {
        HStack(spacing: 4) {
            StudioIconButton(
                systemImage: "plus.rectangle.on.rectangle",
                label: l10n.t("canvas.toolbar.addImages"),
                showTitle: true
            ) {
                store.promptAddImagesToCanvas()
            }

            StudioIconButton(
                systemImage: "folder.badge.plus",
                label: l10n.t("canvas.toolbar.addFolder")
            ) {
                store.promptAddFolderToCanvas()
            }

            pillDivider

            StudioIconButton(
                systemImage: "square.grid.3x3",
                label: l10n.t("canvas.toolbar.arrangeGrid"),
                isDisabled: store.board.items.isEmpty
            ) {
                store.arrangeCanvasGrid()
            }

            StudioIconButton(
                systemImage: "rectangle.grid.2x2",
                label: l10n.t("canvas.toolbar.packOptimal"),
                isDisabled: store.board.items.isEmpty
            ) {
                store.packCanvasOptimal()
            }

            StudioIconButton(
                systemImage: "arrow.up.and.down.square",
                label: l10n.t("canvas.toolbar.normalizeHeight"),
                isDisabled: store.board.items.count < 2
            ) {
                store.normalizeSelectedCanvasItems(.height)
            }

            StudioIconButton(
                systemImage: "arrow.left.and.right.square",
                label: l10n.t("canvas.toolbar.normalizeWidth"),
                isDisabled: store.board.items.count < 2
            ) {
                store.normalizeSelectedCanvasItems(.width)
            }

            StudioIconButton(
                systemImage: "aspectratio",
                label: l10n.t("canvas.toolbar.normalizeSize"),
                isDisabled: store.board.items.count < 2
            ) {
                store.normalizeSelectedCanvasItems(.area)
            }

            pillDivider

            StudioIconButton(
                systemImage: "eye",
                label: l10n.t("canvas.toolbar.quickPeek"),
                isActive: store.canvasQuickPeekItemID != nil,
                isDisabled: store.board.items.isEmpty
            ) {
                store.toggleCanvasQuickPeek()
            }

            StudioIconButton(
                systemImage: "viewfinder",
                label: l10n.t("canvas.toolbar.fitScene"),
                isDisabled: store.board.items.isEmpty
            ) {
                store.triggerCanvasFitScene()
            }

            // Zoom % badge (click to reset 100%)
            Button {
                store.canvasResetZoomTrigger += 1
            } label: {
                Text("\(store.canvasZoomPercent)%")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 26)
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(StudioTheme.cardBackground(scheme))
                    )
            }
            .buttonStyle(.plain)

            pillDivider

            StudioIconButton(
                systemImage: "arrow.uturn.backward",
                label: l10n.t("canvas.toolbar.undo"),
                isDisabled: !store.canUndoCanvas
            ) {
                store.undoCanvas()
            }

            StudioIconButton(
                systemImage: "arrow.uturn.forward",
                label: l10n.t("canvas.toolbar.redo"),
                isDisabled: !store.canRedoCanvas
            ) {
                store.redoCanvas()
            }

            pillDivider

            StudioIconButton(
                systemImage: "folder",
                label: l10n.t("canvas.toolbar.openBoard")
            ) {
                store.promptOpenBoard()
            }

            StudioIconButton(
                systemImage: "square.and.arrow.down",
                label: l10n.t("canvas.toolbar.saveBoard")
            ) {
                store.saveBoard()
            }

            pillDivider

            StudioIconButton(
                systemImage: "minus.rectangle",
                label: l10n.t("canvas.toolbar.removeSelected"),
                isDestructive: true,
                isDisabled: store.selectedCanvasItemIDs.isEmpty
            ) {
                store.removeSelectedCanvasItems()
            }

            StudioIconButton(
                systemImage: "trash.slash",
                label: l10n.t("canvas.toolbar.clearCanvas"),
                isDestructive: true,
                isDisabled: store.board.items.isEmpty
            ) {
                store.clearCanvas()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(StudioTheme.panelBackground(scheme).opacity(0.94))
                .shadow(color: Color.black.opacity(0.36), radius: 14, x: 0, y: 6)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(StudioTheme.strongBorder(scheme), lineWidth: 1)
        )
    }

    private var pillDivider: some View {
        Divider()
            .frame(height: 16)
            .opacity(0.4)
            .padding(.horizontal, 2)
    }
}
