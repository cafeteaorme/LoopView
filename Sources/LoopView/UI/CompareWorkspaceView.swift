import AppKit
import SwiftUI

/// Compare Mode: Side-by-Side or Split Curtain viewport, compact dual-image readout header, decoupled Zoom badge, and bottom filmstrip slot selector.
public struct CompareWorkspaceView: View {
    @ObservedObject public var store: AppStore
    public var isActive: Bool
    @ObservedObject private var l10n: L10n
    @Environment(\.colorScheme) private var scheme

    public init(store: AppStore, isActive: Bool = true) {
        self.store = store
        self.isActive = isActive
        self._l10n = ObservedObject(wrappedValue: store.l10n)
    }

    public var body: some View {
        VStack(spacing: 0) {
            compareHeaderBar
            Divider().overlay(StudioTheme.subtleBorder(scheme))

            ZStack {
                if store.compareLeftItem == nil && store.compareRightItem == nil {
                    emptyCompareState
                } else {
                    CompareViewRepresentable(store: store, isActive: isActive)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !store.filteredItems.isEmpty {
                Divider().overlay(StudioTheme.subtleBorder(scheme))
                bottomFilmstrip
            }
        }
        .background(StudioTheme.windowBackground(scheme))
    }

    // MARK: - Compact Compare Header

    private var compareHeaderBar: some View {
        HStack(spacing: 10) {
            slotReadout(
                badge: l10n.t("compare.leftBadge"),
                badgeColor: StudioTheme.accentCyan,
                item: store.compareLeftItem
            )

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    ForEach(CompareLayoutMode.allCases) { mode in
                        let isSelected = store.compareLayoutMode == mode
                        Button {
                            store.compareLayoutMode = mode
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: mode.sfSymbolName)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(l10n.t(mode.localizationKey))
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            }
                            .foregroundStyle(isSelected ? .white : .secondary)
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(isSelected ? StudioTheme.accentCyan.opacity(0.85) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .studioTooltip(l10n.t("tip.compare.\(mode.rawValue)"))
                    }
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(StudioTheme.cardBackground(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
                )

                StudioIconButton(
                    systemImage: "link",
                    label: l10n.t("compare.syncZoom"),
                    tooltip: l10n.t("tip.compare.syncZoom"),
                    isActive: store.settings.compareSyncZoom,
                    showTitle: true
                ) {
                    store.updateSettings { $0.compareSyncZoom.toggle() }
                }

                StudioIconButton(
                    systemImage: "arrow.left.arrow.right",
                    label: l10n.t("compare.swap"),
                    tooltip: l10n.t("tip.compare.swap")
                ) {
                    store.swapCompareItems()
                }

                StudioIconButton(
                    systemImage: "arrow.counterclockwise",
                    label: l10n.t("compare.resetView"),
                    tooltip: l10n.t("tip.compare.resetView")
                ) {
                    store.compareResetViewTrigger += 1
                }

                CompareZoomBadge(hudState: store.hudState)
            }

            Spacer(minLength: 8)

            slotReadout(
                badge: l10n.t("compare.rightBadge"),
                badgeColor: StudioTheme.accentViolet,
                item: store.compareRightItem
            )
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(StudioTheme.panelBackground(scheme))
    }

    private func slotReadout(badge: String, badgeColor: Color, item: MediaItem?) -> some View {
        HStack(spacing: 7) {
            Text(badge)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(badgeColor)
                )

            if let item {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 6) {
                        if let size = item.pixelSize, size.width > 0, size.height > 0 {
                            Text("\(Int(size.width)) × \(Int(size.height))")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Text(item.formattedFileSize)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
            } else {
                Text(l10n.t("compare.noSlotImage"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: 230, alignment: .leading)
    }

    // MARK: - Empty State

    private var emptyCompareState: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.split.2x1")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(StudioTheme.accentCyan)
            Text(l10n.t("compare.empty.title"))
                .font(.system(size: 15, weight: .semibold))
            Text(l10n.t("compare.empty.subtitle"))
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Bottom Filmstrip Selector

    private var bottomFilmstrip: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            LazyHStack(spacing: 8) {
                ForEach(store.filteredItems) { item in
                    let isLeft = store.compareLeftItem?.id == item.id
                    let isRight = store.compareRightItem?.id == item.id

                    VStack(spacing: 4) {
                        ZStack(alignment: .topLeading) {
                            AsyncThumbnailImage(
                                source: item.source,
                                maxPixelSize: 256,
                                imageLoader: store.imageLoader,
                                contentMode: .fill,
                                animationsEnabled: store.animationsEnabled
                            )
                            .frame(width: 92, height: 60)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                            HStack(spacing: 3) {
                                if isLeft {
                                    Text(l10n.t("compare.leftBadge"))
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(StudioTheme.accentCyan))
                                }
                                if isRight {
                                    Text(l10n.t("compare.rightBadge"))
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(StudioTheme.accentViolet))
                                }
                            }
                            .padding(4)
                        }

                        HStack(spacing: 4) {
                            Button {
                                store.compareLeftItem = item
                            } label: {
                                Text(l10n.t("compare.leftBadge"))
                                    .font(.system(size: 10, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 19)
                                    .background(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .fill(isLeft ? StudioTheme.accentCyan.opacity(0.28) : StudioTheme.elevatedSurface(scheme))
                                    )
                                    .foregroundStyle(isLeft ? StudioTheme.accentCyan : .secondary)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .studioTooltip(l10n.t("compare.filmstrip.setLeft"))

                            Button {
                                store.compareRightItem = item
                            } label: {
                                Text(l10n.t("compare.rightBadge"))
                                    .font(.system(size: 10, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 19)
                                    .background(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .fill(isRight ? StudioTheme.accentViolet.opacity(0.28) : StudioTheme.elevatedSurface(scheme))
                                    )
                                    .foregroundStyle(isRight ? StudioTheme.accentViolet : .secondary)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .studioTooltip(l10n.t("compare.filmstrip.setRight"))
                        }
                        .frame(width: 92)
                    }
                    .padding(5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(StudioTheme.cardBackground(scheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isLeft ? StudioTheme.accentCyan : (isRight ? StudioTheme.accentViolet : StudioTheme.subtleBorder(scheme)),
                                lineWidth: (isLeft || isRight) ? 1.5 : 1
                            )
                    )
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(height: 104)
        .background(StudioTheme.panelBackground(scheme))
    }
}

/// Decoupled leaf Compare Zoom % badge observing `LiveHUDState` directly.
private struct CompareZoomBadge: View {
    @ObservedObject var hudState: LiveHUDState

    var body: some View {
        Text("\(hudState.compareZoomPercent)%")
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(.secondary)
            .frame(minWidth: 40)
    }
}
