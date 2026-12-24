import AppKit
import SwiftUI

// MARK: - 3-Mode Zero-Overlap Thumbnail Grid + Deterministic Marquee + Zero-Conflict Drag-to-Canvas

/// Hosts `.justified` (equal-height adaptive rows), `.uniformGrid` (equal-width cards), and `.masonry` (waterfall columns)
/// with zero thumbnail overlap, zero `PreferenceKey` scroll-frame feedback loops, deterministic marquee hit-testing
/// strictly isolated to empty background space (so card `.onDrag` is NEVER stolen!), and quantized thumbnail cache buckets.
struct BrowserGridContainerView: View {
    @ObservedObject var store: AppStore
    let targetThumbnailSize: Double
    let isActive: Bool
    @ObservedObject private var l10n: L10n
    @Environment(\.colorScheme) private var scheme

    @State private var marqueeStart: CGPoint?
    @State private var marqueeCurrent: CGPoint?
    @State private var marqueeBaseSelection: Set<String> = []
    @State private var lastClickedItemID: String?
    @State private var lastClickTimestamp: CFTimeInterval = 0
    @State private var visibleVerticalRange: ClosedRange<CGFloat> = 0...1800

    private let gridSpacing: CGFloat = 10
    private let gridPadding: CGFloat = 12
    private let cardChromeHeight: CGFloat = 34

    init(store: AppStore, targetThumbnailSize: Double, isActive: Bool = true) {
        self.store = store
        self.targetThumbnailSize = targetThumbnailSize
        self.isActive = isActive
        self._l10n = ObservedObject(wrappedValue: store.l10n)
    }

    var body: some View {
        GeometryReader { geo in
            let contentWidth = max(geo.size.width - gridPadding * 2, 160)
            let targetSize = max(CGFloat(targetThumbnailSize), 100)
            let plan = computeLayoutPlan(
                mode: store.settings.browserLayoutMode,
                items: store.filteredItems,
                contentWidth: contentWidth,
                targetSize: targetSize
            )

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    ZStack(alignment: .topLeading) {
                        // Background hit surface ONLY — marquee drag lives here so it NEVER steals card `.onDrag`!
                        Color.clear
                            .contentShape(Rectangle())
                            .frame(
                                width: contentWidth,
                                height: max(plan.totalHeight, geo.size.height - gridPadding * 2, 120)
                            )
                            .gesture(marqueeDragGesture(cardRects: plan.cardRects))

                        layoutContent(plan: plan, contentWidth: contentWidth)
                            .transaction { $0.animation = nil }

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
                    .background(
                        BrowserScrollViewportObserver { minY, maxY in
                            let overscan: CGFloat = 700
                            let next = max(minY - overscan, 0)...(maxY + overscan)
                            if abs(next.lowerBound - visibleVerticalRange.lowerBound) > 140
                                || abs(next.upperBound - visibleVerticalRange.upperBound) > 140 {
                                visibleVerticalRange = next
                            }
                        }
                    )
                }
                .background(StudioTheme.panelBackground(scheme).opacity(0.55))
                .onChange(of: store.activeItemID) { _, newID in
                    guard isActive, let id = newID, marqueeStart == nil else { return }
                    if store.animationsEnabled {
                        withAnimation(.easeOut(duration: 0.14)) {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    } else {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
                .onChange(of: isActive) { _, nowActive in
                    guard nowActive, let id = store.activeItemID, marqueeStart == nil else { return }
                    DispatchQueue.main.async {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }
        }
    }

    // MARK: - Deterministic Layout Plan (Zero PreferenceKey Feedback Loop!)

    private struct JustifiedRow: Identifiable {
        let id: String
        let imageHeight: CGFloat
        let cells: [(item: MediaItem, width: CGFloat)]
    }

    private struct UniformRow: Identifiable {
        let id: String
        let items: [MediaItem]
    }

    private enum LayoutGeometry {
        case justified(rows: [JustifiedRow])
        case uniform(rows: [UniformRow], colWidth: CGFloat, imageHeight: CGFloat)
        case masonry(columns: [[(item: MediaItem, imageHeight: CGFloat)]], colWidth: CGFloat)
    }

    private struct LayoutPlan {
        let geometry: LayoutGeometry
        let cardRects: [String: CGRect]
        let totalHeight: CGFloat
    }

    private func computeLayoutPlan(
        mode: BrowserLayoutMode,
        items: [MediaItem],
        contentWidth: CGFloat,
        targetSize: CGFloat
    ) -> LayoutPlan {
        switch mode {
        case .justified:
            return buildJustifiedPlan(
                items: items,
                availableWidth: contentWidth,
                targetImageHeight: max(targetSize * 0.78, 86)
            )
        case .uniformGrid:
            return buildUniformPlan(items: items, availableWidth: contentWidth, targetSize: targetSize)
        case .masonry:
            return buildMasonryPlan(items: items, availableWidth: contentWidth, targetSize: targetSize)
        }
    }

    private func buildJustifiedPlan(
        items: [MediaItem],
        availableWidth: CGFloat,
        targetImageHeight: CGFloat
    ) -> LayoutPlan {
        guard !items.isEmpty else {
            return LayoutPlan(geometry: .justified(rows: []), cardRects: [:], totalHeight: 0)
        }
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
                let computedH = floor(min(max(usableImageWidth / max(aspectSum, 0.1), targetImageHeight * 0.60), targetImageHeight * 1.45))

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
                        imageHeight: computedH,
                        cells: cells
                    )
                )
                buffer.removeAll(keepingCapacity: true)
                aspectSum = 0
            }
        }

        if !buffer.isEmpty {
            let h = floor(targetImageHeight)
            let cells: [(MediaItem, CGFloat)] = buffer.map { entry in
                let naturalCardW = floor(entry.aspect * h + horizontalPaddingPerCard)
                let clampedW = min(max(naturalCardW, 76), availableWidth)
                return (entry.item, clampedW)
            }
            rows.append(
                JustifiedRow(
                    id: buffer.first?.item.id ?? UUID().uuidString,
                    imageHeight: h,
                    cells: cells
                )
            )
        }

        // Compute deterministic rects in the ZStack coordinate space
        var rects: [String: CGRect] = [:]
        rects.reserveCapacity(items.count)
        var cursorY: CGFloat = 0
        for row in rows {
            let rowCardH = row.imageHeight + cardChromeHeight
            var cursorX: CGFloat = 0
            for cell in row.cells {
                rects[cell.item.id] = CGRect(x: cursorX, y: cursorY, width: cell.width, height: rowCardH)
                cursorX += cell.width + gridSpacing
            }
            cursorY += rowCardH + gridSpacing
        }
        let totalH = max(cursorY - gridSpacing, 0)
        return LayoutPlan(geometry: .justified(rows: rows), cardRects: rects, totalHeight: totalH)
    }

    private func buildUniformPlan(
        items: [MediaItem],
        availableWidth: CGFloat,
        targetSize: CGFloat
    ) -> LayoutPlan {
        guard !items.isEmpty else {
            return LayoutPlan(geometry: .uniform(rows: [], colWidth: 120, imageHeight: 90), cardRects: [:], totalHeight: 0)
        }
        let columnCount = max(Int(floor((availableWidth + gridSpacing) / (targetSize + gridSpacing))), 1)
        let colWidth = max(floor((availableWidth - gridSpacing * CGFloat(columnCount - 1)) / CGFloat(columnCount)), 88)
        let imageHeight = floor(colWidth * 0.74)
        let cardHeight = imageHeight + cardChromeHeight
        let rowCount = (items.count + columnCount - 1) / columnCount

        var rows: [UniformRow] = []
        rows.reserveCapacity(rowCount)
        var rects: [String: CGRect] = [:]
        rects.reserveCapacity(items.count)

        for r in 0..<rowCount {
            let start = r * columnCount
            let end = min(start + columnCount, items.count)
            let slice = Array(items[start..<end])
            rows.append(UniformRow(id: slice.first?.id ?? "\(r)", items: slice))
            let y = CGFloat(r) * (cardHeight + gridSpacing)
            for (c, item) in slice.enumerated() {
                let x = CGFloat(c) * (colWidth + gridSpacing)
                rects[item.id] = CGRect(x: x, y: y, width: colWidth, height: cardHeight)
            }
        }

        let totalH = CGFloat(rowCount) * cardHeight + CGFloat(max(rowCount - 1, 0)) * gridSpacing
        return LayoutPlan(
            geometry: .uniform(rows: rows, colWidth: colWidth, imageHeight: imageHeight),
            cardRects: rects,
            totalHeight: totalH
        )
    }

    private func buildMasonryPlan(
        items: [MediaItem],
        availableWidth: CGFloat,
        targetSize: CGFloat
    ) -> LayoutPlan {
        guard !items.isEmpty else {
            return LayoutPlan(geometry: .masonry(columns: [], colWidth: 120), cardRects: [:], totalHeight: 0)
        }
        let columnCount = max(Int(floor((availableWidth + gridSpacing) / (targetSize + gridSpacing))), 1)
        let colWidth = max(floor((availableWidth - gridSpacing * CGFloat(columnCount - 1)) / CGFloat(columnCount)), 96)
        let innerImageWidth = max(colWidth - 12, 60)

        var columns: [[(item: MediaItem, imageHeight: CGFloat)]] = Array(repeating: [], count: columnCount)
        var heights: [CGFloat] = Array(repeating: 0, count: columnCount)
        var rects: [String: CGRect] = [:]
        rects.reserveCapacity(items.count)

        for item in items {
            let aspect = clampedAspectRatio(for: item, minRatio: 0.45, maxRatio: 2.4)
            let imgH = max(floor(innerImageWidth / aspect), 64)
            var shortestIdx = 0
            for c in 1..<columnCount where heights[c] < heights[shortestIdx] {
                shortestIdx = c
            }
            let x = CGFloat(shortestIdx) * (colWidth + gridSpacing)
            let y = heights[shortestIdx]
            let cardH = imgH + cardChromeHeight
            columns[shortestIdx].append((item, imgH))
            rects[item.id] = CGRect(x: x, y: y, width: colWidth, height: cardH)
            heights[shortestIdx] += cardH + gridSpacing
        }

        let totalH = max((heights.max() ?? 0) - gridSpacing, 0)
        return LayoutPlan(
            geometry: .masonry(columns: columns, colWidth: colWidth),
            cardRects: rects,
            totalHeight: totalH
        )
    }

    // MARK: - Render Layout Plan

    @ViewBuilder
    private func layoutContent(plan: LayoutPlan, contentWidth: CGFloat) -> some View {
        switch plan.geometry {
        case .justified(let rows):
            LazyVStack(alignment: .leading, spacing: gridSpacing) {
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

        case .uniform(let rows, let colWidth, let imageHeight):
            LazyVStack(alignment: .leading, spacing: gridSpacing) {
                ForEach(rows) { row in
                    HStack(spacing: gridSpacing) {
                        ForEach(row.items) { item in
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

        case .masonry(let columns, let colWidth):
            let totalItems = columns.reduce(0) { $0 + $1.count }
            if totalItems <= 400 {
                // Deterministic non-lazy VStack per column: immune to macOS SwiftUI's multi-column LazyVStack
                // sibling desync / blank-gap bug after Preview Mode return or ScrollViewReader.scrollTo!
                HStack(alignment: .top, spacing: gridSpacing) {
                    ForEach(0..<columns.count, id: \.self) { colIdx in
                        VStack(spacing: gridSpacing) {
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
                        .frame(width: colWidth, alignment: .top)
                    }
                }
                .frame(width: contentWidth, alignment: .leading)
            } else {
                // Large-folder (>400 items) exact-rect viewport-culled ZStack: zero sibling LazyVStack desync,
                // zero blank holes, 120fps scrolling even for 10,000+ images!
                let activeID = store.activeItemID
                let allEntries = columns.flatMap { $0 }
                ZStack(alignment: .topLeading) {
                    ForEach(allEntries, id: \.item.id) { entry in
                        if let rect = plan.cardRects[entry.item.id],
                           rect.maxY >= visibleVerticalRange.lowerBound && rect.minY <= visibleVerticalRange.upperBound || entry.item.id == activeID {
                            cardView(
                                for: entry.item,
                                cardWidth: rect.width,
                                imageHeight: entry.imageHeight,
                                contentMode: .fit,
                                useDarkMatte: false
                            )
                            .offset(x: rect.minX, y: rect.minY)
                            .id(entry.item.id)
                        }
                    }
                }
                .frame(width: contentWidth, height: max(plan.totalHeight, 1), alignment: .topLeading)
            }
        }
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
        let pixelTarget = StudioTheme.quantizedThumbnailSize(for: Int(max(cardWidth, imageHeight) * 2))
        let draggedCount = store.selectedItemIDs.contains(item.id) ? max(store.selectedItems.count, 1) : 1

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
            draggedCount: draggedCount,
            animationsEnabled: store.animationsEnabled,
            imageLoader: store.imageLoader,
            l10n: l10n,
            onInstantClick: {
                handleCardClick(item)
            },
            onEnterPreview: {
                store.enterPreviewMode(for: item, origin: .browserGrid)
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
            onRetouch: {
                store.selectItem(item, mode: .replace)
                store.openRetouchSheet(for: item)
            },
            onCropSaveAs: {
                store.selectItem(item, mode: .replace)
                store.openCropSheet(for: item)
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
            onRename: {
                store.openRenameSheet(for: item)
            },
            onCopySubject: {
                store.copySubjectCutout(for: item)
            },
            onCopyOCR: {
                store.copyRecognizedTextOCR(for: item)
            },
            onStripMetadata: {
                store.stripMetadataForItem(item)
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
    }

    // MARK: - Zero-Delay Click (Item-Identity Double-Click Guard) & Background-Only Marquee

    private func handleCardClick(_ item: MediaItem) {
        let flags = NSEvent.modifierFlags
        let hasModifier = flags.contains(.command) || flags.contains(.shift)
        let now = CACurrentMediaTime()

        if !hasModifier,
           item.id == lastClickedItemID,
           (now - lastClickTimestamp) <= NSEvent.doubleClickInterval {
            lastClickedItemID = nil
            lastClickTimestamp = 0
            store.enterPreviewMode(for: item, origin: .browserGrid)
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

    private func marqueeDragGesture(cardRects: [String: CGRect]) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named("browserGridContent"))
            .onChanged { value in
                guard hypot(value.translation.width, value.translation.height) >= 8 else { return }
                if marqueeStart == nil {
                    // Double-defense: never start marquee if drag began inside any card
                    if cardRects.values.contains(where: { $0.contains(value.startLocation) }) {
                        return
                    }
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
                for (id, frame) in cardRects where frame.intersects(rect) {
                    hitIDs.insert(id)
                    lastHitID = id
                }
                if !hitIDs.isEmpty {
                    let resolvedActive = lastHitID ?? store.filteredItems.first(where: { hitIDs.contains($0.id) })?.id
                    if hitIDs != store.selectedItemIDs {
                        store.setSelection(hitIDs, activeID: resolvedActive)
                    }
                } else if !store.selectedItemIDs.isEmpty {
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
    let draggedCount: Int
    let animationsEnabled: Bool
    let imageLoader: ImageLoaderService
    let l10n: L10n

    let onInstantClick: () -> Void
    let onEnterPreview: () -> Void
    let onSendToCanvas: () -> Void
    let onSetCompareLeft: () -> Void
    let onSetCompareRight: () -> Void
    let onRetouch: () -> Void
    let onCropSaveAs: () -> Void
    let onBatchExport: () -> Void
    let onRevealInFinder: () -> Void
    let onRename: () -> Void
    let onCopySubject: () -> Void
    let onCopyOCR: () -> Void
    let onStripMetadata: () -> Void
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
                    contentMode: contentMode,
                    animationsEnabled: animationsEnabled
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
        } preview: {
            DragThumbnailPreviewView(
                leadItem: item,
                totalCount: draggedCount,
                imageLoader: imageLoader
            )
        }
        .contextMenu {
            Button {
                onEnterPreview()
            } label: {
                Label(l10n.t("preview.enter"), systemImage: "viewfinder")
            }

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
                onRetouch()
            } label: {
                Label(l10n.t("browser.context.retouchStudio"), systemImage: "wand.and.stars")
            }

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
                onCopySubject()
            } label: {
                Label(l10n.t("context.vision.copySubject"), systemImage: "person.and.background.dotted")
            }

            Button {
                onCopyOCR()
            } label: {
                Label(l10n.t("context.vision.copyText"), systemImage: "text.viewfinder")
            }

            Button {
                onStripMetadata()
            } label: {
                Label(l10n.t("context.privacy.stripMetadata"), systemImage: "hand.raised.shield")
            }

            Divider()

            Button {
                onRename()
            } label: {
                Label(l10n.t("context.rename"), systemImage: "pencil")
            }
            .disabled(item.source.isArchiveEntry)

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

// MARK: - Zero-Overhead NSScrollView Clip Viewport Observer (For >400-Item Virtualized Masonry)

private struct BrowserScrollViewportObserver: NSViewRepresentable {
    let onVisibleRangeChanged: (CGFloat, CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onVisibleRangeChanged: onVisibleRangeChanged)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { [weak view] in
            if let view {
                context.coordinator.attachIfNeeded(from: view)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onVisibleRangeChanged = onVisibleRangeChanged
        DispatchQueue.main.async { [weak nsView] in
            if let nsView {
                context.coordinator.attachIfNeeded(from: nsView)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var onVisibleRangeChanged: (CGFloat, CGFloat) -> Void
        private weak var observedClipView: NSClipView?
        private var observers: [NSObjectProtocol] = []

        init(onVisibleRangeChanged: @escaping (CGFloat, CGFloat) -> Void) {
            self.onVisibleRangeChanged = onVisibleRangeChanged
        }

        func attachIfNeeded(from view: NSView) {
            guard let scrollView = view.enclosingScrollView else { return }
            let clip = scrollView.contentView
            guard observedClipView !== clip else { return }
            detach()
            observedClipView = clip
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true

            let nc = NotificationCenter.default
            let report: () -> Void = { [weak self, weak clip] in
                guard let self, let clip else { return }
                let b = clip.bounds
                self.onVisibleRangeChanged(b.minY, b.maxY)
            }
            observers.append(
                nc.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { _ in
                    Task { @MainActor in report() }
                }
            )
            observers.append(
                nc.addObserver(forName: NSView.frameDidChangeNotification, object: clip, queue: .main) { _ in
                    Task { @MainActor in report() }
                }
            )
            report()
        }

        private func detach() {
            for obs in observers {
                NotificationCenter.default.removeObserver(obs)
            }
            observers.removeAll()
            observedClipView = nil
        }

        deinit {
            for obs in observers {
                NotificationCenter.default.removeObserver(obs)
            }
        }
    }
}
