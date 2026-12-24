import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Browser Mode: Left sidebar (source + filters + batch review + favorites + recent),
/// center persistent Single-Image Preview + 3-Mode Zero-Overlap Grid + Floating Multi-Selection Bar + Isolated Collapsible Canvas Drop Dock.
public struct BrowserView: View {
    @ObservedObject public var store: AppStore
    public var isActive: Bool
    @ObservedObject private var l10n: L10n
    @Environment(\.colorScheme) private var scheme
    @Namespace private var layoutSwitcherNS

    @State private var isDropTargeted = false
    @State private var previewSplitRatio: CGFloat = 0.58
    @State private var localThumbnailSize: Double = 160
    @State private var isHoveringSplitDivider = false
    @State private var dragStartSplitRatio: CGFloat?
    @State private var showConfirmTrashRejected = false

    public init(store: AppStore, isActive: Bool = true) {
        self.store = store
        self.isActive = isActive
        self._l10n = ObservedObject(wrappedValue: store.l10n)
        self._previewSplitRatio = State(initialValue: CGFloat(min(max(store.settings.browserSplitRatio, 0.25), 0.80)))
        self._localThumbnailSize = State(initialValue: store.settings.thumbnailSize)
    }

    public var body: some View {
        HStack(spacing: 0) {
            leftSidebar
                .frame(width: 228)

            Divider().overlay(StudioTheme.subtleBorder(scheme))

            centerStage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            DropURLHelper.extractURLs(from: providers) { urls in
                store.openURLs(urls)
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(StudioTheme.accentCyan, style: StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
                    .background(StudioTheme.accentCyan.opacity(0.08))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: store.settings.browserSplitRatio) { _, newRatio in
            let clamped = CGFloat(min(max(newRatio, 0.25), 0.80))
            if dragStartSplitRatio == nil && abs(previewSplitRatio - clamped) > 0.005 {
                previewSplitRatio = clamped
            }
        }
        .onChange(of: store.settings.thumbnailSize) { _, newSize in
            if abs(localThumbnailSize - newSize) > 0.5 {
                localThumbnailSize = newSize
            }
        }
        .onDisappear {
            NSCursor.arrow.set()
        }
        .confirmationDialog(
            l10n.t("browser.batch.confirmTrashRejectedTitle"),
            isPresented: $showConfirmTrashRejected,
            titleVisibility: .visible
        ) {
            Button(l10n.t("browser.batch.trashRejected", store.rejectedCount), role: .destructive) {
                store.trashAllRejected()
            }
            Button(l10n.t("common.cancel"), role: .cancel) {}
        } message: {
            Text(l10n.t("browser.batch.confirmTrashRejectedMessage", store.rejectedCount))
        }
    }

    // MARK: - Left Sidebar

    private var leftSidebar: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 15) {
                sourceSection
                Divider().overlay(StudioTheme.subtleBorder(scheme))
                filtersSection
                if store.approvedCount > 0 || store.rejectedCount > 0 {
                    Divider().overlay(StudioTheme.subtleBorder(scheme))
                    batchReviewActionsSection
                }
                Divider().overlay(StudioTheme.subtleBorder(scheme))
                favoritesSection
                Divider().overlay(StudioTheme.subtleBorder(scheme))
                recentOpenedSection
            }
            .padding(12)
        }
        .background(StudioTheme.panelBackground(scheme))
    }

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(l10n.t("browser.source.title"))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: store.isArchiveContainer ? "doc.zipper" : "folder.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(store.isArchiveContainer ? StudioTheme.accentViolet : StudioTheme.accentCyan)

                    Text(store.currentContainerURL?.lastPathComponent ?? l10n.t("browser.source.none"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 0)

                    if store.isArchiveContainer {
                        Text(l10n.t("browser.source.archiveBadge"))
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(StudioTheme.accentViolet)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(StudioTheme.accentViolet.opacity(0.18)))
                    }
                }

                if !store.allItems.isEmpty {
                    let countText = store.filteredItems.count == store.allItems.count
                        ? l10n.t("browser.source.itemCount", store.allItems.count)
                        : l10n.t("browser.source.filteredCount", store.filteredItems.count, store.allItems.count)
                    Text(countText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(StudioTheme.cardBackground(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
            )

            HStack(spacing: 6) {
                sidebarActionButton(systemImage: "folder", title: l10n.t("toolbar.openFolder")) {
                    store.promptOpenFolder()
                }
                sidebarActionButton(systemImage: "doc.zipper", title: l10n.t("toolbar.openArchive")) {
                    store.promptOpenArchive()
                }
            }
        }
    }

    private func sidebarActionButton(systemImage: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(StudioTheme.elevatedSurface(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
            )
        }
        .buttonStyle(StudioPressButtonStyle(animationsEnabled: store.animationsEnabled))
    }

    private var filtersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(l10n.t("browser.filter.title"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                Spacer()

                if hasActiveFilters {
                    Button(l10n.t("browser.filter.reset")) {
                        store.resetFilters()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(StudioTheme.accentCyan)
                    .studioTooltip(l10n.t("tip.browser.resetFilters"))
                }
            }

            // Search box (guarded against internal drag-drop payload text insertion)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField(l10n.t("browser.filter.searchPlaceholder"), text: $store.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !store.searchQuery.isEmpty {
                    Button {
                        store.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .studioTooltip(l10n.t("tip.browser.clearSearch"))
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 27)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(StudioTheme.cardBackground(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
            )
            .onDrop(of: [.utf8PlainText, .plainText], isTargeted: nil) { _ in
                true
            }

            // Status filter rows
            VStack(spacing: 2) {
                ForEach(BrowserFilterStatus.allCases) { status in
                    let isSelected = store.filterStatus == status
                    let count = countForFilterStatus(status)
                    Button {
                        store.filterStatus = status
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: status.sfSymbolName)
                                .font(.system(size: 12))
                                .foregroundStyle(colorForFilterStatus(status))
                                .frame(width: 15)
                            Text(l10n.t(status.localizationKey))
                                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? .primary : .secondary)
                            Spacer()
                            Text("\(count)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? StudioTheme.accentCyan.opacity(0.15) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            // Min Star Rating
            VStack(alignment: .leading, spacing: 5) {
                Text(l10n.t("browser.filter.minRating"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                HStack(spacing: 4) {
                    ForEach(1...5, id: \.self) { star in
                        let filled = star <= store.filterMinRating
                        Button {
                            store.filterMinRating = (store.filterMinRating == star) ? 0 : star
                        } label: {
                            Image(systemName: filled ? "star.fill" : "star")
                                .font(.system(size: 13))
                                .foregroundStyle(filled ? StudioTheme.maybeAmber : Color.secondary.opacity(0.55))
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .studioTooltip(l10n.t("tip.browser.minRating", star))
                    }
                    Spacer()
                }
            }

            // Color Tag Filter (All / None [untagged only] / 6 Colors)
            VStack(alignment: .leading, spacing: 5) {
                Text(l10n.t("browser.filter.colorTag"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                HStack(spacing: 3) {
                    ForEach(BrowserColorFilter.allCases) { colorFilter in
                        let isSelected = store.filterColor == colorFilter
                        Button {
                            store.filterColor = (isSelected && colorFilter != .all) ? .all : colorFilter
                        } label: {
                            ZStack {
                                if colorFilter == .all {
                                    Image(systemName: "circle.grid.2x2")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(isSelected ? StudioTheme.accentCyan : .secondary)
                                } else if colorFilter == .none {
                                    Image(systemName: "nosign")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(isSelected ? StudioTheme.accentCyan : .secondary)
                                } else if let nsColor = colorFilter.nsColor {
                                    Circle()
                                        .fill(Color(nsColor: nsColor))
                                        .frame(width: 14, height: 14)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Color.white, lineWidth: isSelected ? 2 : 0)
                                        )
                                        .scaleEffect(isSelected ? 1.14 : 1.0)
                                }
                            }
                            .frame(width: 22, height: 22)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill((isSelected && (colorFilter == .all || colorFilter == .none)) ? StudioTheme.accentCyan.opacity(0.18) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .studioTooltip(l10n.t(colorFilter.localizationKey))
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var batchReviewActionsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if store.approvedCount > 0 {
                Button {
                    promptMoveAllApprovedFolder()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(l10n.t("browser.batch.moveApproved", store.approvedCount))
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(StudioTheme.approvedGreen)
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(StudioTheme.approvedGreen.opacity(0.14))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(StudioTheme.approvedGreen.opacity(0.38), lineWidth: 1)
                    )
                }
                .buttonStyle(StudioPressButtonStyle(animationsEnabled: store.animationsEnabled))
                .disabled(store.isArchiveContainer)
                .opacity(store.isArchiveContainer ? 0.45 : 1.0)
            }

            if store.rejectedCount > 0 {
                Button {
                    showConfirmTrashRejected = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(l10n.t("browser.batch.trashRejected", store.rejectedCount))
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(StudioTheme.rejectedRed)
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(StudioTheme.rejectedRed.opacity(0.14))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(StudioTheme.rejectedRed.opacity(0.38), lineWidth: 1)
                    )
                }
                .buttonStyle(StudioPressButtonStyle(animationsEnabled: store.animationsEnabled))
                .disabled(store.isArchiveContainer)
                .opacity(store.isArchiveContainer ? 0.45 : 1.0)
            }
        }
    }

    private func promptMoveAllApprovedFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = l10n.t("browser.batch.moveApproved", store.approvedCount)
        if panel.runModal() == .OK, let url = panel.url {
            store.moveAllApproved(to: url)
        }
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(l10n.t("browser.favorites.title"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                Spacer()

                Button {
                    store.promptAddFavoriteFolder()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(StudioTheme.accentCyan)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .studioTooltip(l10n.t("browser.favorites.add"))
            }

            if store.settings.favoriteFolders.isEmpty {
                Text(l10n.t("browser.favorites.empty"))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(l10n.t("browser.favorites.moveHint"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)

                VStack(spacing: 4) {
                    ForEach(store.settings.favoriteFolders) { folder in
                        HStack(spacing: 6) {
                            Button {
                                store.moveSelected(to: folder)
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(StudioTheme.accentCyan)
                                    Text(folder.name)
                                        .font(.system(size: 12, weight: .medium))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Image(systemName: "arrow.right")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 8)
                                .frame(height: 27)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(StudioTheme.cardBackground(scheme))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(store.selectedItems.isEmpty || store.isArchiveContainer)
                            .opacity((store.selectedItems.isEmpty || store.isArchiveContainer) ? 0.55 : 1.0)
                            .studioTooltip(folder.path)
                            .contextMenu {
                                Button(l10n.t("browser.favorites.remove"), role: .destructive) {
                                    store.removeFavoriteFolder(folder)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var recentOpenedSection: some View {
        let containers = store.settings.recentContainerPaths
        let boards = store.settings.recentBoardPaths
        let hasAny = !containers.isEmpty || !boards.isEmpty

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(l10n.t("browser.recent.title"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                Spacer()

                if hasAny {
                    Button(l10n.t("browser.recent.clear")) {
                        store.clearRecentContainers()
                        store.updateSettings { $0.recentBoardPaths.removeAll() }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }

            if !hasAny {
                Text(l10n.t("browser.recent.empty"))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 3) {
                    ForEach(containers.prefix(6), id: \.self) { path in
                        let url = URL(fileURLWithPath: path)
                        let isArchive = MediaItem.isSupportedArchive(url: url)
                        let isCurrent = store.currentContainerURL?.standardizedFileURL.path == path

                        Button {
                            store.openURLs([url])
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: isArchive ? "doc.zipper" : "clock.arrow.circlepath")
                                    .font(.system(size: 11))
                                    .foregroundStyle(isCurrent ? StudioTheme.accentCyan : .secondary)
                                    .frame(width: 14)
                                Text(url.lastPathComponent)
                                    .font(.system(size: 11.5, weight: isCurrent ? .semibold : .regular))
                                    .foregroundStyle(isCurrent ? .primary : .secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 7)
                            .frame(height: 24)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isCurrent ? StudioTheme.accentCyan.opacity(0.12) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .studioTooltip(path)
                        .contextMenu {
                            Button(l10n.t("browser.favorites.remove"), role: .destructive) {
                                store.removeRecentContainer(path)
                            }
                        }
                    }

                    ForEach(boards.prefix(4), id: \.self) { path in
                        let url = URL(fileURLWithPath: path)
                        Button {
                            store.openBoard(from: url)
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "rectangle.3.group")
                                    .font(.system(size: 11))
                                    .foregroundStyle(StudioTheme.accentViolet)
                                    .frame(width: 14)
                                Text(url.lastPathComponent)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 7)
                            .frame(height: 24)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .studioTooltip(path)
                        .contextMenu {
                            Button(l10n.t("browser.favorites.remove"), role: .destructive) {
                                store.updateSettings { s in
                                    s.recentBoardPaths.removeAll { $0 == path }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Center Stage

    @ViewBuilder
    private var centerStage: some View {
        VStack(spacing: 0) {
            if store.allItems.isEmpty && store.isLoadingFolder {
                folderLoadingState
            } else if store.allItems.isEmpty {
                emptyDropZone
            } else {
                browserControlStrip
                Divider().overlay(StudioTheme.subtleBorder(scheme))

                ZStack(alignment: .bottom) {
                    if store.filteredItems.isEmpty {
                        if store.isLoadingFolder {
                            folderLoadingState
                        } else {
                            noMatchesState
                        }
                    } else {
                        // L11: Single persistent previewStage across expanded & split modes (never tears down SingleImageNSView!)
                        GeometryReader { geo in
                            let expanded = store.isSinglePreviewExpanded
                            let dividerHeight: CGFloat = expanded ? 0 : 7
                            let availableHeight = max(geo.size.height - dividerHeight, 200)
                            let topHeight = expanded
                                ? geo.size.height
                                : max(140, min(availableHeight - 130, availableHeight * previewSplitRatio))
                            let bottomHeight = expanded ? 0 : max(130, availableHeight - topHeight)

                            VStack(spacing: 0) {
                                previewStage
                                    .frame(width: geo.size.width, height: topHeight)
                                    .clipped()

                                if !expanded {
                                    splitDragHandle(availableHeight: availableHeight)
                                        .frame(width: geo.size.width, height: dividerHeight)

                                    BrowserGridContainerView(
                                        store: store,
                                        targetThumbnailSize: localThumbnailSize,
                                        isActive: isActive
                                    )
                                        .frame(width: geo.size.width, height: bottomHeight)
                                        .clipped()
                                }
                            }
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                            .coordinateSpace(name: "browserSplitSpace")
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                    // Floating Multi-Selection Batch Bar (>= 2 selected items)
                    if store.selectedItemIDs.count >= 2 && !store.isSinglePreviewExpanded {
                        multiSelectionBatchBar
                            .padding(.bottom, 12)
                            .padding(.horizontal, 14)
                            .transition(store.animationsEnabled ? .move(edge: .bottom).combined(with: .opacity) : .identity)
                    }
                }
                .animation(
                    store.animationsEnabled ? .spring(response: 0.28, dampingFraction: 0.80) : nil,
                    value: store.selectedItemIDs.count >= 2
                )
            }

            // Bottom Isolated Collapsible Canvas Drop Dock (hovering never re-renders BrowserView!)
            Divider().overlay(StudioTheme.subtleBorder(scheme))
            CanvasDropDockView(store: store)
        }
    }

    private var folderLoadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)
            Text(l10n.t("browser.loading"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var browserControlStrip: some View {
        HStack(spacing: 8) {
            if let active = store.activeItem {
                Text(active.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let size = active.pixelSize, size.width > 0, size.height > 0 {
                    Text("\(Int(size.width)) × \(Int(size.height))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Text(active.formattedFileSize)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
            } else {
                Text(l10n.t("browser.preview.selectHint"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            if store.isLoadingFolder {
                BrowserStreamingLoadingBadge(hudState: store.hudState, l10n: l10n)
            }

            Spacer(minLength: 6)

            // 3-Mode Layout Switcher with matchedGeometryEffect sliding pill
            if !store.isSinglePreviewExpanded {
                HStack(spacing: 2) {
                    ForEach(BrowserLayoutMode.allCases) { layoutMode in
                        let isSelected = store.settings.browserLayoutMode == layoutMode
                        Button {
                            withAnimation(store.animationsEnabled ? .spring(response: 0.28, dampingFraction: 0.82) : nil) {
                                store.updateSettings { $0.browserLayoutMode = layoutMode }
                            }
                        } label: {
                            Image(systemName: layoutMode.sfSymbolName)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(isSelected ? .white : .secondary)
                                .frame(width: 24, height: 22)
                                .background {
                                    if isSelected {
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(StudioTheme.accentCyan.opacity(0.88))
                                            .matchedGeometryEffect(id: "layoutPill", in: layoutSwitcherNS)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .studioTooltip(l10n.t(layoutMode.localizationKey))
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

                // Non-thrashing Thumbnail size slider (commits to settings on drag end)
                HStack(spacing: 4) {
                    Image(systemName: "photo.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    Slider(
                        value: $localThumbnailSize,
                        in: 100...240,
                        onEditingChanged: { editing in
                            if !editing {
                                store.updateSettings { $0.thumbnailSize = localThumbnailSize }
                            }
                        }
                    )
                    .frame(width: 70)
                    .focusable(false)
                    Image(systemName: "photo.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
            }

            // Auto-Advance toggle
            StudioIconButton(
                systemImage: "arrow.right.to.line",
                label: l10n.t("settings.workflow.autoAdvance"),
                tooltip: l10n.t("tip.browser.autoAdvance"),
                isActive: store.settings.autoAdvanceOnReview
            ) {
                store.updateSettings { $0.autoAdvanceOnReview.toggle() }
            }

            // Sort menu
            Menu {
                ForEach(BrowserSortOrder.allCases) { order in
                    Button {
                        store.sortOrder = order
                    } label: {
                        HStack {
                            Text(l10n.t(order.localizationKey))
                            if store.sortOrder == order {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 11))
                    Text(l10n.t(store.sortOrder.localizationKey))
                        .font(.system(size: 11.5))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(StudioTheme.cardBackground(scheme))
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .studioTooltip(l10n.t("tip.browser.sortOrder"))

            // Enter Full-Window Lightbox Preview Mode
            StudioIconButton(
                systemImage: "viewfinder",
                label: l10n.t("preview.enter"),
                tooltip: l10n.t("tip.browser.enterPreview"),
                isDisabled: store.activeItem == nil
            ) {
                if let active = store.activeItem {
                    store.enterPreviewMode(for: active, origin: .browserGrid)
                }
            }

            // Split / Full preview toggle
            StudioIconButton(
                systemImage: store.isSinglePreviewExpanded ? "rectangle.split.1x2" : "arrow.up.left.and.arrow.down.right",
                label: l10n.t("browser.preview.toggleSplit"),
                tooltip: l10n.t("tip.browser.toggleSplit"),
                isActive: store.isSinglePreviewExpanded
            ) {
                withAnimation(store.animationsEnabled ? .spring(response: 0.24, dampingFraction: 0.86) : nil) {
                    store.isSinglePreviewExpanded.toggle()
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(StudioTheme.panelBackground(scheme).opacity(0.75))
    }

    private func splitDragHandle(availableHeight: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(StudioTheme.panelBackground(scheme))
            Rectangle()
                .fill(StudioTheme.subtleBorder(scheme))
                .frame(height: 1)
            Capsule(style: .continuous)
                .fill(isHoveringSplitDivider ? StudioTheme.accentCyan : Color.secondary.opacity(0.42))
                .frame(width: 38, height: 3)
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            isHoveringSplitDivider = hovering
            if hovering {
                NSCursor.resizeUpDown.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("browserSplitSpace"))
                .onChanged { value in
                    if dragStartSplitRatio == nil {
                        dragStartSplitRatio = previewSplitRatio
                    }
                    guard let startRatio = dragStartSplitRatio, availableHeight > 1 else { return }
                    let deltaRatio = value.translation.height / availableHeight
                    previewSplitRatio = min(max(startRatio + deltaRatio, 0.25), 0.80)
                }
                .onEnded { _ in
                    dragStartSplitRatio = nil
                    store.updateSettings { $0.browserSplitRatio = Double(previewSplitRatio) }
                }
        )
    }

    private var previewStage: some View {
        ZStack(alignment: .bottom) {
            StudioTheme.windowBackground(scheme)
            if let item = store.activeItem {
                SingleImageViewRepresentable(store: store, item: item, isActive: isActive)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                PreviewAnimationControlBar(store: store, hudState: store.hudState, l10n: l10n)
                    .padding(.bottom, 10)
            } else {
                Text(l10n.t("browser.preview.selectHint"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if store.isVisionProcessing {
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.small)
                    Text(l10n.t("vision.processing"))
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule(style: .continuous).fill(StudioTheme.panelBackground(scheme).opacity(0.92)))
                .overlay(Capsule(style: .continuous).strokeBorder(StudioTheme.accentCyan.opacity(0.45), lineWidth: 1))
                .padding(.bottom, 14)
            }
        }
    }

    // MARK: - Floating Multi-Selection Batch Bar

    private var multiSelectionBatchBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.badge.questionmark")
                    .font(.system(size: 12))
                    .foregroundStyle(StudioTheme.accentCyan)
                Text(l10n.t("browser.selection.count", store.selectedItemIDs.count))
                    .font(.system(size: 12, weight: .semibold))
            }
            .padding(.leading, 4)

            Divider().frame(height: 16).opacity(0.4)

            StudioIconButton(
                systemImage: "rectangle.stack.badge.plus",
                label: l10n.t("toolbar.sendToCanvas"),
                tooltip: l10n.t("tip.toolbar.sendToCanvas"),
                showTitle: true
            ) {
                store.addMediaItemsToCanvas(
                    store.selectedItems,
                    switchToCanvas: false,
                    showFeedback: true,
                    autoFit: store.board.items.isEmpty
                )
            }

            StudioIconButton(
                systemImage: "rectangle.split.2x1",
                label: l10n.t("toolbar.compareSelected"),
                tooltip: l10n.t("tip.toolbar.compareSelected")
            ) {
                store.compareSelectedItems()
            }

            Divider().frame(height: 16).opacity(0.4)

            StudioIconButton(
                systemImage: "checkmark.circle.fill",
                label: l10n.t("review.status.approved"),
                tooltip: l10n.t("tip.review.approve")
            ) {
                store.setReviewStatus(.approved)
            }

            StudioIconButton(
                systemImage: "questionmark.circle.fill",
                label: l10n.t("review.status.maybe"),
                tooltip: l10n.t("tip.review.maybe")
            ) {
                store.setReviewStatus(.maybe)
            }

            StudioIconButton(
                systemImage: "xmark.circle.fill",
                label: l10n.t("review.status.rejected"),
                tooltip: l10n.t("tip.review.reject")
            ) {
                store.setReviewStatus(.rejected)
            }

            Divider().frame(height: 16).opacity(0.4)

            StudioIconButton(
                systemImage: "trash",
                label: l10n.t("browser.context.moveToTrash"),
                tooltip: l10n.t("tip.preview.moveToTrash"),
                isDestructive: true,
                isDisabled: store.isArchiveContainer
            ) {
                store.recycleSelectedToTrash()
            }

            StudioIconButton(
                systemImage: "xmark",
                label: l10n.t("browser.selection.clear"),
                tooltip: l10n.t("tip.browser.clearSelection")
            ) {
                store.clearSelection()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(StudioTheme.elevatedSurface(scheme).opacity(0.96))
                .shadow(color: Color.black.opacity(0.38), radius: 14, x: 0, y: 6)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(StudioTheme.accentCyan.opacity(0.45), lineWidth: 1)
        )
    }

    // MARK: - Empty States

    private var emptyDropZone: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [StudioTheme.accentCyan.opacity(0.18), StudioTheme.accentViolet.opacity(0.18)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 76, height: 76)
                Image(systemName: "photo.stack")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(StudioTheme.accentCyan)
            }

            VStack(spacing: 6) {
                Text(l10n.t("browser.empty.title"))
                    .font(.system(size: 16, weight: .semibold))
                Text(l10n.t("browser.empty.subtitle"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }

            HStack(spacing: 10) {
                Button {
                    store.promptOpenFolder()
                } label: {
                    Label(l10n.t("toolbar.openFolder"), systemImage: "folder.badge.plus")
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(StudioTheme.accentCyan.opacity(0.2))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(StudioTheme.accentCyan.opacity(0.55), lineWidth: 1)
                        )
                }
                .buttonStyle(StudioPressButtonStyle(animationsEnabled: store.animationsEnabled))

                Button {
                    store.promptOpenArchive()
                } label: {
                    Label(l10n.t("toolbar.openArchive"), systemImage: "doc.zipper")
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(StudioTheme.cardBackground(scheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(StudioTheme.strongBorder(scheme), lineWidth: 1)
                        )
                }
                .buttonStyle(StudioPressButtonStyle(animationsEnabled: store.animationsEnabled))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(StudioTheme.subtleBorder(scheme), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .padding(28)
        )
    }

    private var noMatchesState: some View {
        VStack(spacing: 10) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
            Text(l10n.t("browser.empty.noMatches"))
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.secondary)
            Button(l10n.t("browser.filter.reset")) {
                store.resetFilters()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Helpers

    private var hasActiveFilters: Bool {
        store.filterStatus != .all || store.filterMinRating > 0 || store.filterColor != .all || !store.searchQuery.isEmpty
    }

    private func countForFilterStatus(_ status: BrowserFilterStatus) -> Int {
        switch status {
        case .all: return store.allItems.count
        case .approved: return store.allItems.filter { $0.review.status == .approved }.count
        case .maybe: return store.allItems.filter { $0.review.status == .maybe }.count
        case .rejected: return store.allItems.filter { $0.review.status == .rejected }.count
        case .unreviewed: return store.allItems.filter { $0.review.status == .none }.count
        }
    }

    private func colorForFilterStatus(_ status: BrowserFilterStatus) -> Color {
        switch status {
        case .all: return StudioTheme.accentCyan
        case .approved: return StudioTheme.approvedGreen
        case .maybe: return StudioTheme.maybeAmber
        case .rejected: return StudioTheme.rejectedRed
        case .unreviewed: return .secondary
        }
    }
}

// MARK: - Decoupled Browser Streaming Loading Pill

private struct BrowserStreamingLoadingBadge: View {
    @ObservedObject var hudState: LiveHUDState
    @ObservedObject var l10n: L10n

    var body: some View {
        HStack(spacing: 5) {
            ProgressView()
                .controlSize(.mini)
            Text(hudState.loadingMessage ?? l10n.t("browser.loading"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(StudioTheme.accentCyan)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Capsule().fill(StudioTheme.accentCyan.opacity(0.14)))
    }
}

// MARK: - Isolated Canvas Drop Dock Subview (Zero Grid Re-render on Drag Hover, Auto-Expands When Collapsed)

private struct CanvasDropDockView: View {
    @ObservedObject var store: AppStore
    @ObservedObject private var l10n: L10n
    @Environment(\.colorScheme) private var scheme

    @State private var isDockDropTargeted = false

    init(store: AppStore) {
        self.store = store
        self._l10n = ObservedObject(wrappedValue: store.l10n)
    }

    var body: some View {
        let isExpanded = store.settings.showBrowserCanvasDock || isDockDropTargeted

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(store.animationsEnabled ? .spring(response: 0.25, dampingFraction: 0.84) : nil) {
                        store.updateSettings { $0.showBrowserCanvasDock.toggle() }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: store.settings.showBrowserCanvasDock ? "chevron.down" : "chevron.up")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Image(systemName: "rectangle.3.group")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isDockDropTargeted ? StudioTheme.accentCyan : StudioTheme.accentViolet)
                        Text(l10n.t("browser.dock.title"))
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(l10n.t("browser.dock.count", store.board.items.count))
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(StudioTheme.accentCyan)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(StudioTheme.accentCyan.opacity(0.16)))
                    }
                    .frame(height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .studioTooltip(l10n.t("browser.dock.toggle"))

                if !isExpanded {
                    Text(l10n.t("browser.dock.dropHint"))
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if !store.selectedItems.isEmpty {
                    Button {
                        store.addMediaItemsToCanvas(
                            store.selectedItems,
                            switchToCanvas: false,
                            showFeedback: true,
                            autoFit: store.board.items.isEmpty
                        )
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .bold))
                            Text(l10n.t("toolbar.sendToCanvas"))
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(StudioTheme.accentCyan)
                        .padding(.horizontal, 8)
                        .frame(height: 23)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(StudioTheme.accentCyan.opacity(0.14))
                        )
                    }
                    .buttonStyle(StudioPressButtonStyle(animationsEnabled: store.animationsEnabled))
                    .studioTooltip(l10n.t("tip.browser.dockAddSelected"))
                }

                if !store.board.items.isEmpty {
                    Button {
                        store.clearCanvas()
                    } label: {
                        Text(l10n.t("browser.dock.clear"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(StudioTheme.rejectedRed)
                            .padding(.horizontal, 7)
                            .frame(height: 23)
                    }
                    .buttonStyle(StudioPressButtonStyle(animationsEnabled: store.animationsEnabled))
                    .studioTooltip(l10n.t("tip.canvas.clearCanvas"))
                }

                Button {
                    store.workspaceMode = .canvas
                    if !store.board.items.isEmpty {
                        store.triggerCanvasFitScene()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(l10n.t("browser.dock.openCanvas"))
                            .font(.system(size: 11, weight: .semibold))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .frame(height: 23)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [StudioTheme.accentCyan.opacity(0.9), StudioTheme.accentViolet.opacity(0.9)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                    )
                }
                .buttonStyle(StudioPressButtonStyle(animationsEnabled: store.animationsEnabled))
                .studioTooltip(l10n.t("tip.browser.dockOpenCanvas"))
            }
            .padding(.horizontal, 12)
            .frame(height: 38)

            if isExpanded {
                Group {
                    if store.board.items.isEmpty || isDockDropTargeted {
                        HStack(spacing: 8) {
                            Image(systemName: "tray.and.arrow.down")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(isDockDropTargeted ? StudioTheme.accentCyan : .secondary)
                            Text(l10n.t("browser.dock.dropHint"))
                                .font(.system(size: 11.5, weight: isDockDropTargeted ? .semibold : .regular))
                                .foregroundStyle(isDockDropTargeted ? StudioTheme.accentCyan : .secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(
                                    isDockDropTargeted ? StudioTheme.accentCyan : StudioTheme.subtleBorder(scheme),
                                    style: StrokeStyle(lineWidth: isDockDropTargeted ? 2.0 : 1, dash: [5, 4])
                                )
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(isDockDropTargeted ? StudioTheme.accentCyan.opacity(0.14) : Color.clear)
                                )
                        )
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 6) {
                                ForEach(store.board.items) { cItem in
                                    AsyncThumbnailImage(
                                        source: cItem.source,
                                        maxPixelSize: 256,
                                        imageLoader: store.imageLoader,
                                        contentMode: .fill,
                                        animationsEnabled: store.animationsEnabled
                                    )
                                    .frame(width: 44, height: 34)
                                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
                                    )
                                    .studioTooltip(cItem.displayName)
                                }
                            }
                            .padding(.horizontal, 12)
                        }
                        .padding(.bottom, 8)
                    }
                }
                .frame(height: 44)
            }
        }
        .background(
            isDockDropTargeted
            ? StudioTheme.accentCyan.opacity(scheme == .dark ? 0.16 : 0.11)
            : StudioTheme.panelBackground(scheme)
        )
        .overlay(alignment: .top) {
            if isDockDropTargeted {
                Rectangle()
                    .fill(StudioTheme.accentCyan)
                    .frame(height: 2)
            }
        }
        .animation(store.animationsEnabled ? .spring(response: 0.24, dampingFraction: 0.84) : nil, value: isDockDropTargeted)
        .onDrop(of: [.utf8PlainText, .plainText, .fileURL], isTargeted: $isDockDropTargeted) { providers in
            DropURLHelper.handleCanvasDrop(providers: providers, store: store, switchToCanvas: false)
        }
    }
}
