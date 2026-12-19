import AppKit
import SwiftUI

// MARK: - Card Frame Preference Key (for Rubber-Band Marquee Selection)

private struct ThumbnailCardFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

// MARK: - 3-Mode Zero-Overlap Thumbnail Grid + Rubber-Band Marquee

/// Hosts `.justified` (equal-height adaptive rows), `.uniformGrid` (equal-width cards), and `.masonry` (waterfall columns)
/// with zero thumbnail overlap, zero-delay single/double click, Shift-range / Cmd-toggle / Marquee multi-select, and Drag-to-Canvas.
struct BrowserGridContainerView: View {
    @ObservedObject var store: AppStore
    @ObservedObject private var l10n: L10n
    @Environment(\.colorScheme) private var scheme

    @State private var cardFrames: [String: CGRect] = [:]
    @State private var marqueeStart: CGPoint?
    @State private var marqueeCurrent: CGPoint?
    @State private var marqueeBaseSelection: Set<String> = []
    @State private var lastClickedItemID: String?
    @State private var lastClickTimestamp: CFTimeInterval = 0

    private let gridSpacing: CGFloat = 10
    private let gridPadding: CGFloat = 12
    private let cardChromeHeight: CGFloat = 34

    init(store: AppStore) {
        self.store = store
        self._l10n = ObservedObject(wrappedValue: store.l10n)
    }

    var body: some View {
        GeometryReader { geo in
            let contentWidth = max(geo.size.width - gridPadding * 2, 160)
            let targetSize = max(CGFloat(store.settings.thumbnailSize), 100)

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    ZStack(alignment: .topLeading) {
                        // Background hit surface for marquee drag starting on empty grid space
                        Color.clear
                            .contentShape(Rectangle())
                            .frame(minWidth: contentWidth, minHeight: max(geo.size.height - gridPadding * 2, 120))

                        layoutContent(contentWidth: contentWidth, targetSize: targetSize)

                        if let rect = activeMarqueeRect {
                            Rectangle()
                                .fill(StudioTheme.accentCyan.opacity(0.14))
                                .overlay(
                                    Rectangle()
                                        .strokeBorder(StudioTheme.accentCyan, lineWidth: 1.5)
                                )
                                .frame(width: rect.width, height: rect.height)
                                .offset(x: rect.minX, y: rect.minY)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(gridPadding)
                    .coordinateSpace(name: "browserGridContent")
                    .onPreferenceChange(ThumbnailCardFrameKey.self) { frames in
                        cardFrames = frames
                    }
                    .gesture(marqueeDragGesture)
                }
                .background(StudioTheme.panelBackground(scheme).opacity(0.55))
                .onChange(of: store.activeItemID) { _, newID in
                    if let id = newID, marqueeStart == nil {
                        if store.animationsEnabled {
                            withAnimation(.easeOut(duration: 0.14)) {
                                proxy.scrollTo(id, anchor: .center)
                            }
                        } else {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 3 Layout Engines

    @ViewBuilder
    private func layoutContent(contentWidth: CGFloat, targetSize: CGFloat) -> some View {
        switch store.settings.browserLayoutMode {
        case .justified:
            justifiedLayout(contentWidth: contentWidth, targetSize: targetSize)
        case .uniformGrid:
            uniformGridLayout(contentWidth: contentWidth, targetSize: targetSize)
        case .masonry:
            masonryLayout(contentWidth: contentWidth, targetSize: targetSize)
        }
    }

    // 1. Justified (Equal-Height Adaptive Rows, Default)
    private struct JustifiedRow: Identifiable {
        let id: String
        let imageHeight: CGFloat
        let cells: [(item: MediaItem, width: CGFloat)]
    }

    private func justifiedLayout(contentWidth: CGFloat, targetSize: CGFloat) -> some View {
        let rows = computeJustifiedRows(
            items: store.filteredItems,
            availableWidth: contentWidth,
            targetImageHeight: max(targetSize * 0.78, 86)
        )

        return LazyVStack(alignment: .leading, spacing: gridSpacing) {
            ForEach(rows) { row in
                HStack(spacing: gridSpacing) {
                    ForEach(row.cells, id: \.item.id) { cell in
                        cardView(
                            for: cell.item,
                            cardWidth: cell.width,
                            imageHeight: row.imageHeight,
                            contentMode: .fill,
                            useDarkMatte: false
                        )
                        .id(cell.item.id)
                    }
                }
            }
        }
        .frame(width: contentWidth, alignment: .leading)
    }

    private func computeJustifiedRows(
        items: [MediaItem],
        availableWidth: CGFloat,
        targetImageHeight: CGFloat
    ) -> [JustifiedRow] {
        guard !items.isEmpty else { return [] }
        let horizontalPaddingPerCard: CGFloat = 12
        var rows: [JustifiedRow] = []
        var buffer: [(item: MediaItem, aspect: CGFloat)] = []
        var aspectSum: CGFloat = 0

        for item in items {
            let aspect = clampedAspectRatio(for: item, minRatio: 0.45, maxRatio: 2.8)
            buffer.append((item, aspect))
            aspectSum += aspect

            let totalGaps = gridSpacing * CGFloat(max(buffer.count - 1, 0))
            let totalChromeW = horizontalPaddingPerCard * CGFloat(buffer.count)
            let naturalWidth = aspectSum * targetImageHeight + totalGaps + totalChromeW

            if naturalWidth >= availableWidth {
                let usableImageWidth = max(availableWidth - totalGaps - totalChromeW, 60)
                let computedH = min(max(usableImageWidth / max(aspectSum, 0.1), targetImageHeight * 0.60), targetImageHeight * 1.45)

                var cells: [(MediaItem, CGFloat)] = []
                var usedWidth: CGFloat = 0
                for idx in buffer.indices {
                    let entry = buffer[idx]
                    let w: CGFloat
                    if idx == buffer.count - 1 {
                        w = max(floor(availableWidth - usedWidth), 72)
                    } else {
                        w = max(floor(entry.aspect * computedH + horizontalPaddingPerCard), 72)
                        usedWidth += w + gridSpacing
                    }
                    cells.append((entry.item, w))
                }

                rows.append(
                    JustifiedRow(
                        id: buffer.first?.item.id ?? UUID().uuidString,
                        imageHeight: floor(computedH),
                        cells: cells
                    )
                )
                buffer.removeAll(keepingCapacity: true)
                aspectSum = 0
            }
        }

        // Last incomplete row keeps natural height (never awkwardly stretched)
        if !buffer.isEmpty {
            let cells: [(MediaItem, CGFloat)] = buffer.map { entry in
                let naturalCardW = floor(entry.aspect * targetImageHeight + horizontalPaddingPerCard)
                let clampedW = min(max(naturalCardW, 76), availableWidth)
                return (entry.item, clampedW)
            }
            rows.append(
                JustifiedRow(
                    id: buffer.first?.item.id ?? UUID().uuidString,
                    imageHeight: floor(targetImageHeight),
                    cells: cells
                )
            )
        }

        return rows
    }

    // 2. Uniform Grid (Equal-Width Uniform Cards with uncropped .fit inside dark matte)
    private func uniformGridLayout(contentWidth: CGFloat, targetSize: CGFloat) -> some View {
        let columnCount = max(Int(floor((contentWidth + gridSpacing) / (targetSize + gridSpacing))), 1)
        let colWidth = max(floor((contentWidth - gridSpacing * CGFloat(columnCount - 1)) / CGFloat(columnCount)), 88)
        let imageHeight = floor(colWidth * 0.74)
        let items = store.filteredItems
        let rowCount = (items.count + columnCount - 1) / columnCount

        return LazyVStack(alignment: .leading, spacing: gridSpacing) {
            ForEach(0..<rowCount, id: \.self) { rowIdx in
                let start = rowIdx * columnCount
                let end = min(start + columnCount, items.count)
                HStack(spacing: gridSpacing) {
                    ForEach(start..<end, id: \.self) { idx in
                        let item = items[idx]
                        cardView(
                            for: item,
                            cardWidth: colWidth,
                            imageHeight: imageHeight,
                            contentMode: .fit,
                            useDarkMatte: true
                        )
                        .id(item.id)
                    }
                }
            }
        }
        .frame(width: contentWidth, alignment: .leading)
    }

    // 3. Masonry Waterfall (Equal-Width Columns, True Aspect Heights, Zero Overlap)
    private func masonryLayout(contentWidth: CGFloat, targetSize: CGFloat) -> some View {
        let columnCount = max(Int(floor((contentWidth + gridSpacing) / (targetSize + gridSpacing))), 1)
        let colWidth = max(floor((contentWidth - gridSpacing * CGFloat(columnCount - 1)) / CGFloat(columnCount)), 96)
        let innerImageWidth = max(colWidth - 12, 60)

        var columns: [[(item: MediaItem, imageHeight: CGFloat)]] = Array(repeating: [], count: columnCount)
        var heights: [CGFloat] = Array(repeating: 0, count: columnCount)

        for item in store.filteredItems {
            let aspect = clampedAspectRatio(for: item, minRatio: 0.45, maxRatio: 2.4)
            let imgH = max(floor(innerImageWidth / aspect), 64)
            var shortestIdx = 0
            for c in 1..<columnCount where heights[c] < heights[shortestIdx] {
                shortestIdx = c
            }
            columns[shortestIdx].append((item, imgH))
            heights[shortestIdx] += imgH + cardChromeHeight + gridSpacing
        }

        return HStack(alignment: .top, spacing: gridSpacing) {
            ForEach(0..<columnCount, id: \.self) { colIdx in
                LazyVStack(spacing: gridSpacing) {
                    ForEach(columns[colIdx], id: \.item.id) { entry in
                        cardView(
                            for: entry.item,
                            cardWidth: colWidth,
                            imageHeight: entry.imageHeight,
                            contentMode: .fit,
                            useDarkMatte: false
                        )
                        .id(entry.item.id)
                    }
                }
                .frame(width: colWidth)
            }
        }
        .frame(width: contentWidth, alignment: .leading)
    }

    // MARK: - Card Builder

    private func cardView(
        for item: MediaItem,
        cardWidth: CGFloat,
        imageHeight: CGFloat,
        contentMode: ContentMode,
        useDarkMatte: Bool
    ) -> some View {
        let isSelected = store.selectedItemIDs.contains(item.id)
        let isActive = store.activeItemID == item.id
        let pixelTarget = max(Int(max(cardWidth, imageHeight) * 2), 240)

        return BrowserThumbnailCard(
            item: item,
            cardWidth: cardWidth,
            imageHeight: imageHeight,
            cardChromeHeight: cardChromeHeight,
            pixelTarget: pixelTarget,
            contentMode: contentMode,
            useDarkMatte: useDarkMatte,
            isSelected: isSelected,
            isActive: isActive,
            animationsEnabled: store.animationsEnabled,
            imageLoader: store.imageLoader,
            l10n: l10n,
            onInstantClick: {
                handleCardClick(item)
            },
            onSendToCanvas: {
                if !store.selectedItemIDs.contains(item.id) {
                    store.selectItem(item, mode: .replace)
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
                store.selectItem(item, mode: .replace)
                store.showCropSheet = true
            },
            onBatchExport: {
                if !store.selectedItemIDs.contains(item.id) {
                    store.selectItem(item, mode: .replace)
                }
                store.showBatchExportSheet = true
            },
            onRevealInFinder: {
                store.revealInFinder(item)
            },
            onMoveToTrash: {
                if !store.selectedItemIDs.contains(item.id) {
                    store.selectItem(item, mode: .replace)
                }
                store.recycleSelectedToTrash()
            },
            dragItemsProvider: {
                let itemsToDrag = store.selectedItemIDs.contains(item.id) ? store.selectedItems : [item]
                return DropURLHelper.makeItemProvider(for: itemsToDrag)
            }
        )
        .background(
            GeometryReader { cardGeo in
                Color.clear.preference(
                    key: ThumbnailCardFrameKey.self,
                    value: [item.id: cardGeo.frame(in: .named("browserGridContent"))]
                )
            }
        )
    }

    // MARK: - Zero-Delay Click (Item-Identity Double-Click Guard) & Marquee Gestures

    private func handleCardClick(_ item: MediaItem) {
        let flags = NSEvent.modifierFlags
        let hasModifier = flags.contains(.command) || flags.contains(.shift)
        let now = CACurrentMediaTime()

        if !hasModifier,
           item.id == lastClickedItemID,
           (now - lastClickTimestamp) <= NSEvent.doubleClickInterval {
            // Reset immediately so a rapid 3rd click never re-triggers expand
            lastClickedItemID = nil
            lastClickTimestamp = 0
            store.selectItem(item, mode: .replace)
            withAnimation(store.animationsEnabled ? .spring(response: 0.24, dampingFraction: 0.86) : nil) {
                store.isSinglePreviewExpanded = true
            }
            return
        }

        if flags.contains(.shift) {
            lastClickedItemID = nil
            lastClickTimestamp = 0
            store.selectItem(item, mode: .range)
        } else if flags.contains(.command) {
            lastClickedItemID = nil
            lastClickTimestamp = 0
            store.selectItem(item, mode: .toggle)
        } else {
            lastClickedItemID = item.id
            lastClickTimestamp = now
            store.selectItem(item, mode: .replace)
        }
    }

    private var activeMarqueeRect: CGRect? {
        guard let start = marqueeStart, let current = marqueeCurrent else { return nil }
        let w = abs(current.x - start.x)
        let h = abs(current.y - start.y)
        guard hypot(w, h) >= 8 else { return nil }
        return CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: w,
            height: h
        )
    }

    private var marqueeDragGesture: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named("browserGridContent"))
            .onChanged { value in
                guard hypot(value.translation.width, value.translation.height) >= 8 else { return }
                if marqueeStart == nil {
                    let flags = NSEvent.modifierFlags
                    let additive = flags.contains(.shift) || flags.contains(.command)
                    marqueeBaseSelection = additive ? store.selectedItemIDs : []
                    marqueeStart = value.startLocation
                    lastClickedItemID = nil
                    lastClickTimestamp = 0
                }
                marqueeCurrent = value.location
                guard let rect = activeMarqueeRect else { return }

                var hitIDs = marqueeBaseSelection
                var lastHitID: String?
                for (id, frame) in cardFrames where frame.intersects(rect) {
                    hitIDs.insert(id)
                    lastHitID = id
                }
                if !hitIDs.isEmpty {
                    let resolvedActive = lastHitID ?? store.filteredItems.first(where: { hitIDs.contains($0.id) })?.id
                    store.setSelection(hitIDs, activeID: resolvedActive)
                } else {
                    store.setSelection([], activeID: nil)
                }
            }
            .onEnded { _ in
                marqueeStart = nil
                marqueeCurrent = nil
                marqueeBaseSelection = []
            }
    }

    private func clampedAspectRatio(for item: MediaItem, minRatio: CGFloat, maxRatio: CGFloat) -> CGFloat {
        guard let size = item.pixelSize, size.width > 0, size.height > 0 else {
            return 4.0 / 3.0
        }
        return min(max(size.width / size.height, minRatio), maxRatio)
    }
}

// MARK: - Zero-Overlap Thumbnail Card

private struct BrowserThumbnailCard: View {
    let item: MediaItem
    let cardWidth: CGFloat
    let imageHeight: CGFloat
    let cardChromeHeight: CGFloat
    let pixelTarget: Int
    let contentMode: ContentMode
    let useDarkMatte: Bool
    let isSelected: Bool
    let isActive: Bool
    let animationsEnabled: Bool
    let imageLoader: ImageLoaderService
    let l10n: L10n

    let onInstantClick: () -> Void
    let onSendToCanvas: () -> Void
    let onSetCompareLeft: () -> Void
    let onSetCompareRight: () -> Void
    let onCropSaveAs: () -> Void
    let onBatchExport: () -> Void
    let onRevealInFinder: () -> Void
    let onMoveToTrash: () -> Void
    let dragItemsProvider: () -> NSItemProvider

    @Environment(\.colorScheme) private var scheme
    @State private var isHovering = false

    var body: some View {
        let innerWidth = max(cardWidth - 12, 48)
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topTrailing) {
                AsyncThumbnailImage(
                    source: item.source,
                    maxPixelSize: pixelTarget,
                    imageLoader: imageLoader,
                    contentMode: contentMode
                )
                .frame(width: innerWidth, height: imageHeight)
                .background(
                    useDarkMatte
                    ? (scheme == .dark ? Color.black.opacity(0.36) : Color.black.opacity(0.06))
                    : Color.primary.opacity(0.04)
                )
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
            .frame(width: innerWidth, height: imageHeight)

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
            .frame(width: innerWidth, height: 16)
        }
        .padding(6)
        .frame(width: cardWidth, height: imageHeight + cardChromeHeight, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? StudioTheme.accentCyan.opacity(scheme == .dark ? 0.17 : 0.12) : StudioTheme.cardBackground(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    isActive
                    ? StudioTheme.accentCyan
                    : (isSelected
                        ? StudioTheme.accentCyan.opacity(0.58)
                        : (isHovering ? StudioTheme.strongBorder(scheme) : StudioTheme.subtleBorder(scheme))),
                    lineWidth: isActive ? 2 : 1
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .scaleEffect(isHovering && animationsEnabled ? 1.012 : 1.0)
        .shadow(
            color: isHovering && animationsEnabled ? Color.black.opacity(scheme == .dark ? 0.28 : 0.12) : Color.clear,
            radius: isHovering && animationsEnabled ? 6 : 0,
            x: 0,
            y: isHovering && animationsEnabled ? 2 : 0
        )
        .animation(animationsEnabled ? .spring(response: 0.22, dampingFraction: 0.82) : nil, value: isHovering)
        .animation(animationsEnabled ? .easeOut(duration: 0.14) : nil, value: isSelected)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
        }
        .onTapGesture {
            onInstantClick()
        }
        .onDrag {
            dragItemsProvider()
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
