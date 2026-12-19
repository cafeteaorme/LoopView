import AppKit
import SwiftUI

/// Browser Mode: Left sidebar (source + filters + favorite move destinations), center split Thumbnail Grid + Live Single-Image Preview.
public struct BrowserView: View {
    @ObservedObject public var store: AppStore
    @ObservedObject private var l10n: L10n
    @Environment(\.colorScheme) private var scheme

    @State private var isDropTargeted = false
    @State private var previewSplitRatio: CGFloat = 0.58
    @State private var isHoveringSplitDivider = false
    @State private var dragStartSplitRatio: CGFloat?
    @State private var showConfirmTrashRejected = false

    public init(store: AppStore) {
        self.store = store
        self._l10n = ObservedObject(wrappedValue: store.l10n)
        self._previewSplitRatio = State(initialValue: CGFloat(min(max(store.settings.browserSplitRatio, 0.25), 0.80)))
    }

    public var body: some View {
        HStack(spacing: 0) {
            leftSidebar
                .frame(width: 224)

            Divider().overlay(StudioTheme.subtleBorder(scheme))

            centerStage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onDrop(of: ["public.file-url"], isTargeted: $isDropTargeted) { providers in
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
            VStack(alignment: .leading, spacing: 16) {
                sourceSection
                Divider().overlay(StudioTheme.subtleBorder(scheme))
                filtersSection
                if store.approvedCount > 0 || store.rejectedCount > 0 {
                    Divider().overlay(StudioTheme.subtleBorder(scheme))
                    batchReviewActionsSection
                }
                Divider().overlay(StudioTheme.subtleBorder(scheme))
                favoritesSection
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
        .buttonStyle(.plain)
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
                }
            }

            // Search box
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
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }

            // Color Tag dots
            VStack(alignment: .leading, spacing: 5) {
                Text(l10n.t("browser.filter.colorTag"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                HStack(spacing: 7) {
                    ForEach(ColorTag.allCases.filter { $0 != .none }) { tag in
                        let isSelected = store.filterColorTag == tag
                        Button {
                            store.filterColorTag = isSelected ? .none : tag
                        } label: {
                            Circle()
                                .fill(StudioTheme.swiftUIColor(for: tag))
                                .frame(width: 15, height: 15)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white, lineWidth: isSelected ? 2 : 0)
                                )
                                .scaleEffect(isSelected ? 1.18 : 1.0)
                        }
                        .buttonStyle(.plain)
                        .help(l10n.t(tag.localizationKey))
                    }
                    Spacer()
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
                .buttonStyle(.plain)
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
                .buttonStyle(.plain)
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
                .help(l10n.t("browser.favorites.add"))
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
                            }
                            .buttonStyle(.plain)
                            .disabled(store.selectedItems.isEmpty || store.isArchiveContainer)
                            .opacity((store.selectedItems.isEmpty || store.isArchiveContainer) ? 0.55 : 1.0)
                            .help(folder.path)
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

    // MARK: - Center Stage

    @ViewBuilder
    private var centerStage: some View {
        if store.allItems.isEmpty && !store.isLoadingFolder {
            emptyDropZone
        } else {
            VStack(spacing: 0) {
                browserControlStrip
                Divider().overlay(StudioTheme.subtleBorder(scheme))

                if store.filteredItems.isEmpty {
                    noMatchesState
                } else if store.isSinglePreviewExpanded {
                    previewStage
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    GeometryReader { geo in
                        let dividerHeight: CGFloat = 7
                        let availableHeight = max(geo.size.height - dividerHeight, 200)
                        let topHeight = max(140, min(availableHeight - 120, availableHeight * previewSplitRatio))
                        let bottomHeight = max(120, availableHeight - topHeight)

                        VStack(spacing: 0) {
                            previewStage
                                .frame(width: geo.size.width, height: topHeight)
                                .clipped()

                            splitDragHandle(availableHeight: availableHeight)
                                .frame(width: geo.size.width, height: dividerHeight)

                            thumbnailGridPane
                                .frame(width: geo.size.width, height: bottomHeight)
                                .clipped()
                        }
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                        .coordinateSpace(name: "browserSplitSpace")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var browserControlStrip: some View {
        HStack(spacing: 10) {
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

            Spacer()

            // Auto-Advance on Review toggle
            StudioIconButton(
                systemImage: "arrow.right.to.line",
                label: l10n.t("settings.workflow.autoAdvance"),
                isActive: store.settings.autoAdvanceOnReview,
                showTitle: true
            ) {
                store.updateSettings { $0.autoAdvanceOnReview.toggle() }
            }

            // Thumbnail size slider (visible when grid is shown)
            if !store.isSinglePreviewExpanded {
                HStack(spacing: 5) {
                    Image(systemName: "photo.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    Slider(
                        value: Binding(
                            get: { store.settings.thumbnailSize },
                            set: { newVal in store.updateSettings { $0.thumbnailSize = newVal } }
                        ),
                        in: 100...240
                    )
                    .frame(width: 78)
                    Image(systemName: "photo.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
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

            // Split / Full preview toggle
            StudioIconButton(
                systemImage: store.isSinglePreviewExpanded ? "rectangle.split.1x2" : "arrow.up.left.and.arrow.down.right",
                label: l10n.t("browser.preview.toggleSplit"),
                isActive: store.isSinglePreviewExpanded
            ) {
                withAnimation(.easeInOut(duration: 0.16)) {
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
                NSCursor.resizeUpDown.push()
            } else {
                NSCursor.pop()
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
        ZStack {
            StudioTheme.windowBackground(scheme)
            if let item = store.activeItem {
                SingleImageViewRepresentable(store: store, item: item)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(l10n.t("browser.preview.selectHint"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var thumbnailGridPane: some View {
        let cellSize = max(CGFloat(store.settings.thumbnailSize), 100)
        let columns = [GridItem(.adaptive(minimum: cellSize, maximum: cellSize + 36), spacing: 10)]

        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(store.filteredItems) { item in
                        ThumbnailCardView(
                            item: item,
                            cellSize: cellSize,
                            isSelected: store.selectedItemIDs.contains(item.id),
                            isActive: store.activeItemID == item.id,
                            imageLoader: store.imageLoader,
                            l10n: l10n,
                            onSelect: { extending in
                                store.selectItem(item, extending: extending)
                            },
                            onDoubleClick: {
                                store.selectItem(item, extending: false)
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    store.isSinglePreviewExpanded = true
                                }
                            },
                            onSendToCanvas: {
                                if !store.selectedItemIDs.contains(item.id) {
                                    store.selectItem(item, extending: false)
                                }
                                store.sendSelectedToCanvas()
                            },
                            onSetCompareLeft: {
                                store.setCompareLeft(item)
                            },
                            onSetCompareRight: {
                                store.setCompareRight(item)
                            },
                            onCropSaveAs: {
                                store.selectItem(item, extending: false)
                                store.showCropSheet = true
                            },
                            onBatchExport: {
                                if !store.selectedItemIDs.contains(item.id) {
                                    store.selectItem(item, extending: false)
                                }
                                store.showBatchExportSheet = true
                            },
                            onRevealInFinder: {
                                store.revealInFinder(item)
                            },
                            onMoveToTrash: {
                                if !store.selectedItemIDs.contains(item.id) {
                                    store.selectItem(item, extending: false)
                                }
                                store.recycleSelectedToTrash()
                            }
                        )
                        .id(item.id)
                    }
                }
                .padding(12)
            }
            .background(StudioTheme.panelBackground(scheme).opacity(0.55))
            .onChange(of: store.activeItemID) { _, newID in
                if let id = newID {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }
        }
    }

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
                .buttonStyle(.plain)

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
                .buttonStyle(.plain)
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
        store.filterStatus != .all || store.filterMinRating > 0 || store.filterColorTag != .none || !store.searchQuery.isEmpty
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

// MARK: - Thumbnail Card

private struct ThumbnailCardView: View {
    let item: MediaItem
    let cellSize: CGFloat
    let isSelected: Bool
    let isActive: Bool
    let imageLoader: ImageLoaderService
    let l10n: L10n

    let onSelect: (Bool) -> Void
    let onDoubleClick: () -> Void
    let onSendToCanvas: () -> Void
    let onSetCompareLeft: () -> Void
    let onSetCompareRight: () -> Void
    let onCropSaveAs: () -> Void
    let onBatchExport: () -> Void
    let onRevealInFinder: () -> Void
    let onMoveToTrash: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topTrailing) {
                AsyncThumbnailImage(
                    source: item.source,
                    maxPixelSize: Int(cellSize * 2),
                    imageLoader: imageLoader
                )
                .frame(height: cellSize * 0.72)
                .frame(maxWidth: .infinity)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                // Top badges: status + color tag
                HStack(spacing: 4) {
                    if item.review.colorTag != .none {
                        Circle()
                            .fill(StudioTheme.swiftUIColor(for: item.review.colorTag))
                            .frame(width: 9, height: 9)
                            .overlay(Circle().strokeBorder(Color.black.opacity(0.45), lineWidth: 0.7))
                    }
                    if item.review.status != .none {
                        Image(systemName: item.review.status.sfSymbolName)
                            .font(.system(size: 13))
                            .foregroundStyle(StudioTheme.statusColor(for: item.review.status))
                            .shadow(color: .black.opacity(0.6), radius: 2, x: 0, y: 1)
                    }
                }
                .padding(5)
            }

            HStack(spacing: 4) {
                Text(item.name)
                    .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 2)

                if item.review.rating > 0 {
                    HStack(spacing: 1) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 8.5))
                            .foregroundStyle(StudioTheme.maybeAmber)
                        Text("\(item.review.rating)")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(StudioTheme.maybeAmber)
                    }
                }
            }
            .padding(.horizontal, 2)
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? StudioTheme.accentCyan.opacity(scheme == .dark ? 0.16 : 0.12) : StudioTheme.cardBackground(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    isActive ? StudioTheme.accentCyan : (isSelected ? StudioTheme.accentCyan.opacity(0.55) : StudioTheme.subtleBorder(scheme)),
                    lineWidth: isActive ? 2 : 1
                )
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            onDoubleClick()
        }
        .onTapGesture(count: 1) {
            let flags = NSEvent.modifierFlags
            let extending = flags.contains(.command) || flags.contains(.shift)
            onSelect(extending)
        }
        .contextMenu {
            Button {
                onSendToCanvas()
            } label: {
                Label(l10n.t("browser.context.sendToCanvas"), systemImage: "rectangle.stack.badge.plus")
            }

            Divider()

            Button {
                onSetCompareLeft()
            } label: {
                Label(l10n.t("browser.context.setCompareLeft"), systemImage: "rectangle.lefthalf.filled")
            }

            Button {
                onSetCompareRight()
            } label: {
                Label(l10n.t("browser.context.setCompareRight"), systemImage: "rectangle.righthalf.filled")
            }

            Divider()

            Button {
                onCropSaveAs()
            } label: {
                Label(l10n.t("browser.context.cropSaveAs"), systemImage: "crop")
            }

            Button {
                onBatchExport()
            } label: {
                Label(l10n.t("browser.context.batchExport"), systemImage: "square.and.arrow.up")
            }

            Button {
                onRevealInFinder()
            } label: {
                Label(l10n.t("browser.context.revealInFinder"), systemImage: "arrow.up.forward.square")
            }

            Divider()

            Button(role: .destructive) {
                onMoveToTrash()
            } label: {
                Label(l10n.t("browser.context.moveToTrash"), systemImage: "trash")
            }
            .disabled(item.source.isArchiveEntry)
        }
    }
}
