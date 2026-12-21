import AppKit
import SwiftUI

/// Canvas Mode: Hosts native AppKit `CanvasViewRepresentable` with decoupled live Zoom HUD,
/// floating studio pill toolbar, and edge-to-edge Pure Fullscreen mode with top-edge hover exit HUD.
public struct CanvasWorkspaceView: View {
    @ObservedObject public var store: AppStore
    public var isActive: Bool
    @ObservedObject private var l10n: L10n
    @Environment(\.colorScheme) private var scheme

    @State private var isHoveringTopEdge = false
    @State private var showEntryHint = false
    @State private var hintDismissTask: Task<Void, Never>?

    public init(store: AppStore, isActive: Bool = true) {
        self.store = store
        self.isActive = isActive
        self._l10n = ObservedObject(wrappedValue: store.l10n)
    }

    public var body: some View {
        ZStack {
            CanvasViewRepresentable(store: store, isActive: isActive)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if store.isCanvasPureFullscreen {
                pureFullscreenTopOverlay
            } else {
                // Floating bottom studio pill toolbar
                VStack {
                    Spacer()
                    floatingPillToolbar
                        .padding(.bottom, 16)
                        .padding(.horizontal, 16)
                }
            }
        }
        .onChange(of: store.isCanvasPureFullscreen) { _, entering in
            hintDismissTask?.cancel()
            if entering {
                showEntryHint = true
                hintDismissTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_400_000_000)
                    guard !Task.isCancelled else { return }
                    showEntryHint = false
                }
            } else {
                showEntryHint = false
                isHoveringTopEdge = false
            }
        }
        .onDisappear {
            hintDismissTask?.cancel()
        }
    }

    // MARK: - Pure Fullscreen Top-Edge Hover HUD

    private var pureFullscreenTopOverlay: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                // 20pt invisible top-edge hover trigger strip
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 22)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        if hovering {
                            isHoveringTopEdge = true
                        }
                    }

                if isHoveringTopEdge {
                    HStack(spacing: 10) {
                        HStack(spacing: 5) {
                            Image(systemName: "rectangle.3.group")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(StudioTheme.accentCyan)
                            Text(l10n.t("browser.dock.count", store.board.items.count))
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        }

                        Divider().frame(height: 14).opacity(0.4)

                        CanvasZoomBadge(hudState: store.hudState, store: store)

                        Divider().frame(height: 14).opacity(0.4)

                        Button {
                            store.exitCanvasPureFullscreen()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.down.right.and.arrow.up.left")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(l10n.t("canvas.pureFullscreen.exit"))
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(StudioTheme.accentCyan.opacity(0.88))
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(StudioPressButtonStyle(animationsEnabled: store.animationsEnabled))
                        .studioTooltip(l10n.t("tip.canvas.exitPureFullscreen"))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(StudioTheme.panelBackground(scheme).opacity(0.92))
                            .shadow(color: Color.black.opacity(0.42), radius: 14, x: 0, y: 6)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(StudioTheme.strongBorder(scheme), lineWidth: 1)
                    )
                    .padding(.top, 12)
                    .onHover { hovering in
                        isHoveringTopEdge = hovering
                    }
                    .transition(store.animationsEnabled ? .move(edge: .top).combined(with: .opacity) : .identity)
                } else if showEntryHint {
                    Text(l10n.t("canvas.pureFullscreen.hint"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(StudioTheme.panelBackground(scheme).opacity(0.84))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
                        )
                        .padding(.top, 14)
                        .allowsHitTesting(false)
                        .transition(store.animationsEnabled ? .opacity : .identity)
                }
            }
            .animation(store.animationsEnabled ? .spring(response: 0.24, dampingFraction: 0.84) : nil, value: isHoveringTopEdge)
            .animation(store.animationsEnabled ? .easeOut(duration: 0.22) : nil, value: showEntryHint)

            Spacer()
        }
    }

    // MARK: - Bottom Floating Studio Pill Toolbar

    private var floatingPillToolbar: some View {
        HStack(spacing: 4) {
            StudioIconButton(
                systemImage: "plus.rectangle.on.rectangle",
                label: l10n.t("canvas.toolbar.addImages"),
                tooltip: l10n.t("tip.canvas.addImages"),
                showTitle: true
            ) {
                store.promptAddImagesToCanvas()
            }

            StudioIconButton(
                systemImage: "folder.badge.plus",
                label: l10n.t("canvas.toolbar.addFolder"),
                tooltip: l10n.t("tip.canvas.addFolder")
            ) {
                store.promptAddFolderToCanvas()
            }

            pillDivider

            StudioIconButton(
                systemImage: "square.grid.3x3",
                label: l10n.t("canvas.toolbar.arrangeGrid"),
                tooltip: l10n.t("tip.canvas.arrangeGrid"),
                isDisabled: store.board.items.isEmpty
            ) {
                store.arrangeCanvasGrid()
            }

            StudioIconButton(
                systemImage: "rectangle.grid.2x2",
                label: l10n.t("canvas.toolbar.packOptimal"),
                tooltip: l10n.t("tip.canvas.packOptimal"),
                isDisabled: store.board.items.isEmpty
            ) {
                store.packCanvasOptimal()
            }

            StudioIconButton(
                systemImage: "arrow.up.and.down.square",
                label: l10n.t("canvas.toolbar.normalizeHeight"),
                tooltip: l10n.t("tip.canvas.normalizeHeight"),
                isDisabled: store.board.items.count < 2
            ) {
                store.normalizeSelectedCanvasItems(.height)
            }

            StudioIconButton(
                systemImage: "arrow.left.and.right.square",
                label: l10n.t("canvas.toolbar.normalizeWidth"),
                tooltip: l10n.t("tip.canvas.normalizeWidth"),
                isDisabled: store.board.items.count < 2
            ) {
                store.normalizeSelectedCanvasItems(.width)
            }

            StudioIconButton(
                systemImage: "aspectratio",
                label: l10n.t("canvas.toolbar.normalizeSize"),
                tooltip: l10n.t("tip.canvas.normalizeSize"),
                isDisabled: store.board.items.count < 2
            ) {
                store.normalizeSelectedCanvasItems(.area)
            }

            pillDivider

            StudioIconButton(
                systemImage: "eye",
                label: l10n.t("canvas.toolbar.quickPeek"),
                tooltip: l10n.t("tip.canvas.quickPeek"),
                isActive: store.canvasQuickPeekItemID != nil,
                isDisabled: store.board.items.isEmpty
            ) {
                store.toggleCanvasQuickPeek()
            }

            StudioIconButton(
                systemImage: "viewfinder",
                label: l10n.t("canvas.toolbar.fitScene"),
                tooltip: l10n.t("tip.canvas.fitScene"),
                isDisabled: store.board.items.isEmpty
            ) {
                store.triggerCanvasFitScene()
            }

            StudioIconButton(
                systemImage: "arrow.up.left.and.arrow.down.right.rectangle",
                label: l10n.t("canvas.toolbar.pureFullscreen"),
                tooltip: l10n.t("tip.canvas.pureFullscreen"),
                isActive: store.isCanvasPureFullscreen
            ) {
                store.toggleCanvasPureFullscreen()
            }

            // Decoupled live Zoom % badge (never rebuilds CanvasWorkspaceView during zoom!)
            CanvasZoomBadge(hudState: store.hudState, store: store)

            pillDivider

            StudioIconButton(
                systemImage: "arrow.uturn.backward",
                label: l10n.t("canvas.toolbar.undo"),
                tooltip: l10n.t("tip.canvas.undo"),
                isDisabled: !store.canUndoCanvas
            ) {
                store.undoCanvas()
            }

            StudioIconButton(
                systemImage: "arrow.uturn.forward",
                label: l10n.t("canvas.toolbar.redo"),
                tooltip: l10n.t("tip.canvas.redo"),
                isDisabled: !store.canRedoCanvas
            ) {
                store.redoCanvas()
            }

            pillDivider

            StudioIconButton(
                systemImage: "folder",
                label: l10n.t("canvas.toolbar.openBoard"),
                tooltip: l10n.t("tip.canvas.openBoard")
            ) {
                store.promptOpenBoard()
            }

            StudioIconButton(
                systemImage: "square.and.arrow.down",
                label: l10n.t("canvas.toolbar.saveBoard"),
                tooltip: l10n.t("tip.canvas.saveBoard")
            ) {
                store.saveBoard()
            }

            pillDivider

            StudioIconButton(
                systemImage: "minus.rectangle",
                label: l10n.t("canvas.toolbar.removeSelected"),
                tooltip: l10n.t("tip.canvas.removeSelected"),
                isDestructive: true,
                isDisabled: store.selectedCanvasItemIDs.isEmpty
            ) {
                store.removeSelectedCanvasItems()
            }

            StudioIconButton(
                systemImage: "trash.slash",
                label: l10n.t("canvas.toolbar.clearCanvas"),
                tooltip: l10n.t("tip.canvas.clearCanvas"),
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

/// Decoupled leaf Zoom % badge observing `LiveHUDState` directly.
private struct CanvasZoomBadge: View {
    @ObservedObject var hudState: LiveHUDState
    let store: AppStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            store.canvasResetZoomTrigger += 1
        } label: {
            Text("\(hudState.canvasZoomPercent)%")
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 26)
                .padding(.horizontal, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(StudioTheme.cardBackground(scheme))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .studioTooltip(store.l10n.t("tip.canvas.resetZoom"))
    }
}
