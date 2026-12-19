import AppKit
import CoreGraphics
import Foundation

/// Pure AppKit infinite reference-board canvas engineered for Apple Magic Trackpad ergonomics,
/// LOD-cached CoreGraphics rendering, 180ms smooth zoom-fit/restore animations, 220ms smart-zone
/// two-finger double-tap removal, hover mini action pills, Canvas Quick Peek, multi-selection,
/// corner resize, rotation handle, drag & drop from Finder, grayscale preview, and live eyedropper.
@MainActor
public final class CanvasNSView: NSView {
    // MARK: - LOD Bucket

    private enum ImageLOD: Int, Comparable {
        case low = 512
        case medium = 1280
        case full = 0

        static func < (lhs: ImageLOD, rhs: ImageLOD) -> Bool {
            lhs.rank < rhs.rank
        }

        private var rank: Int {
            switch self {
            case .low: return 0
            case .medium: return 1
            case .full: return 2
            }
        }

        var maxPixelSize: Int? {
            self == .full ? nil : rawValue
        }

        static func bucket(forRenderedPixels pixels: CGFloat) -> ImageLOD {
            if pixels <= 460 { return .low }
            if pixels <= 1280 { return .medium }
            return .full
        }
    }

    private struct CacheKey: Hashable {
        let sourceKey: String
        let lod: ImageLOD
        let grayscale: Bool
    }

    // MARK: - Animation, Restore & Hover Types

    private struct ZoomRestoreState {
        let itemID: UUID
        let previousViewport: CanvasViewportState
    }

    private struct ViewportAnimation {
        let startViewport: CanvasViewportState
        let targetViewport: CanvasViewportState
        let startTime: CFTimeInterval
        let duration: CFTimeInterval
        let deferStoreSync: Bool
    }

    private enum HoverMiniAction: Equatable {
        case zoomToggle
        case remove
    }

    // MARK: - Corner / Handle Types

    private enum CornerHandle: CaseIterable {
        case topLeft
        case topRight
        case bottomRight
        case bottomLeft

        func localSign() -> CGPoint {
            switch self {
            case .topLeft: return CGPoint(x: -0.5, y: -0.5)
            case .topRight: return CGPoint(x: 0.5, y: -0.5)
            case .bottomRight: return CGPoint(x: 0.5, y: 0.5)
            case .bottomLeft: return CGPoint(x: -0.5, y: 0.5)
            }
        }
    }

    private enum InteractionMode {
        case none
        case panning(lastViewPoint: CGPoint)
        case draggingItems(
            startWorldPoint: CGPoint,
            initialPositions: [UUID: CGPoint],
            didMove: Bool
        )
        case resizingItem(
            itemID: UUID,
            corner: CornerHandle,
            initialItem: CanvasItem,
            oppositeWorldCorner: CGPoint,
            didMove: Bool
        )
        case rotatingItem(
            itemID: UUID,
            initialRotation: Double,
            startAngleRadians: Double,
            didMove: Bool
        )
        case marquee(
            startViewPoint: CGPoint,
            currentViewPoint: CGPoint,
            initialSelection: Set<UUID>,
            additive: Bool
        )
    }

    // MARK: - State

    public weak var store: AppStore?

    private var localItems: [CanvasItem] = []
    private var selectedIDs: Set<UUID> = []
    private var viewport: CanvasViewportState = CanvasViewportState(offsetX: 80, offsetY: 80, zoom: 1.0)
    private var lastSyncedBoardID: UUID?
    private var lastFitSceneTrigger: Int = 0
    private var lastResetZoomTrigger: Int = 0
    private var isSyncingViewportToStore: Bool = false
    private var hasDeferredViewportCommit: Bool = false
    private var pendingFitScene: Bool = false

    // Smooth camera animation & double-click zoom-fit <-> restore
    private var zoomRestoreState: ZoomRestoreState?
    private var viewportAnimation: ViewportAnimation?
    private var animationTimer: Timer?

    // Two-finger double-tap remove (220ms smart zone disambiguation)
    private var pendingRightTapItemID: UUID?
    private var pendingRightTapTime: CFTimeInterval = 0
    private var pendingRightTapEvent: NSEvent?
    private var pendingRightMenuTimer: Timer?

    // Hover mini action pill state
    private var hoveredItemID: UUID?
    private var hoveredMiniAction: HoverMiniAction?

    // Canvas Quick Peek overlay state
    private var quickPeekItemID: UUID?
    private var quickPeekOpacity: CGFloat = 0.0
    private var quickPeekFadeStartTime: CFTimeInterval?
    private var quickPeekZoom: CGFloat = 1.0
    private var quickPeekPan: CGPoint = .zero
    private var isDraggingQuickPeek: Bool = false
    private var lastQuickPeekDragPoint: CGPoint = .zero
    private var isHoveringQuickPeekClose: Bool = false

    // Interaction & Space-pan/tap state
    private var interaction: InteractionMode = .none
    private var isSpacePressed: Bool = false
    private var spaceDidPan: Bool = false
    private var spaceDownTime: CFTimeInterval = 0
    private var isDropHighlighted: Bool = false
    private var hoverPoint: CGPoint?
    private var isRotatingWithTrackpad: Bool = false
    private var activeRotateHUDDegrees: Double?

    // Image & grayscale caches keyed by (source, LOD, grayscale)
    private var imageCache: [CacheKey: CGImage] = [:]
    private var inFlightLoads: Set<CacheKey> = []
    private var trackingAreaRef: NSTrackingArea?
    private var languageObserver: NSObjectProtocol?

    private let minZoom: Double = 0.05
    private let maxZoom: Double = 32.0
    private let handleVisualRadius: CGFloat = 5.0
    private let handleHitRadius: CGFloat = 11.0
    private let rotateHandleOffset: CGFloat = 26.0
    private let zoomAnimationDuration: CFTimeInterval = 0.18
    private let rightTapDisambiguationWindow: CFTimeInterval = 0.22

    // MARK: - Init

    public init(store: AppStore) {
        self.store = store
        super.init(frame: .zero)
        commonInit()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        clipsToBounds = true
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.drawsAsynchronously = true
        registerForDraggedTypes([.fileURL])

        languageObserver = NotificationCenter.default.addObserver(
            forName: .looopLanguageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.needsDisplay = true
            }
        }
    }

    deinit {
        animationTimer?.invalidate()
        pendingRightMenuTimer?.invalidate()
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
    }

    // MARK: - NSView Overrides

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            window?.acceptsMouseMovedEvents = true
        }
    }

    public override func layout() {
        super.layout()
        if pendingFitScene && bounds.width > 20 && bounds.height > 20 {
            pendingFitScene = false
            fitSceneToViewport(deferStoreSync: true, animated: false)
        }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if pendingFitScene && newSize.width > 20 && newSize.height > 20 {
            pendingFitScene = false
            fitSceneToViewport(deferStoreSync: true, animated: false)
        }
    }

    // MARK: - Sync from AppStore

    public func syncFromStore(_ store: AppStore) {
        self.store = store

        let boardChanged = (lastSyncedBoardID != store.board.id)
        if boardChanged {
            lastSyncedBoardID = store.board.id
            cancelViewportAnimation()
            cancelPendingRightTapMenu()
            zoomRestoreState = nil
            hoveredItemID = nil
            hoveredMiniAction = nil
            viewport = store.board.viewport
            if imageCache.count > 160 {
                imageCache.removeAll(keepingCapacity: true)
            }
        }

        // Only overwrite local items when not mid-drag/resize/rotate
        if !isActiveItemTransform {
            localItems = store.board.items
            selectedIDs = store.selectedCanvasItemIDs
            let validIDs = Set(localItems.map(\.id))
            if let hid = hoveredItemID, !validIDs.contains(hid) {
                hoveredItemID = nil
                hoveredMiniAction = nil
            }
            if let restored = zoomRestoreState, !validIDs.contains(restored.itemID) {
                zoomRestoreState = nil
            }
        }

        // Sync Canvas Quick Peek overlay state
        if store.canvasQuickPeekItemID != quickPeekItemID {
            quickPeekItemID = store.canvasQuickPeekItemID
            quickPeekZoom = 1.0
            quickPeekPan = .zero
            isDraggingQuickPeek = false
            isHoveringQuickPeekClose = false
            if let peekID = quickPeekItemID {
                cancelPendingRightTapMenu()
                hoveredItemID = nil
                hoveredMiniAction = nil
                quickPeekOpacity = 0.0
                quickPeekFadeStartTime = CACurrentMediaTime()
                ensureAnimationTimerRunning()
                if let peekItem = localItems.first(where: { $0.id == peekID }) {
                    requestImageLoad(item: peekItem, lod: .full, grayscale: store.isGrayscalePreview)
                }
            } else {
                quickPeekOpacity = 0.0
                quickPeekFadeStartTime = nil
            }
        }

        var didApplyViewportTrigger = false

        if store.canvasFitSceneTrigger != lastFitSceneTrigger {
            lastFitSceneTrigger = store.canvasFitSceneTrigger
            didApplyViewportTrigger = true
            fitSceneToViewport(deferStoreSync: true, animated: bounds.width > 20 && bounds.height > 20)
        }

        if store.canvasResetZoomTrigger != lastResetZoomTrigger {
            lastResetZoomTrigger = store.canvasResetZoomTrigger
            didApplyViewportTrigger = true
            resetZoomTo100(deferStoreSync: true, animated: true)
        }

        if !isSyncingViewportToStore && !boardChanged && !didApplyViewportTrigger
            && !pendingFitScene && !hasDeferredViewportCommit && viewportAnimation == nil {
            let dv = abs(store.board.viewport.zoom - viewport.zoom)
            let dx = abs(store.board.viewport.offsetX - viewport.offsetX)
            let dy = abs(store.board.viewport.offsetY - viewport.offsetY)
            if dv > 0.001 || dx > 2.0 || dy > 2.0 {
                viewport = store.board.viewport
            }
        }

        updateCursor()
        needsDisplay = true
    }

    private var isActiveItemTransform: Bool {
        switch interaction {
        case .draggingItems, .resizingItem, .rotatingItem:
            return true
        case .none, .panning, .marquee:
            return isRotatingWithTrackpad
        }
    }

    // MARK: - Coordinate Conversion

    private func worldToView(_ pt: CGPoint) -> CGPoint {
        CGPoint(
            x: pt.x * CGFloat(viewport.zoom) + CGFloat(viewport.offsetX),
            y: pt.y * CGFloat(viewport.zoom) + CGFloat(viewport.offsetY)
        )
    }

    private func viewToWorld(_ pt: CGPoint) -> CGPoint {
        let z = max(CGFloat(viewport.zoom), 0.001)
        return CGPoint(
            x: (pt.x - CGFloat(viewport.offsetX)) / z,
            y: (pt.y - CGFloat(viewport.offsetY)) / z
        )
    }

    private func visibleWorldRect() -> CGRect {
        let tl = viewToWorld(bounds.origin)
        let br = viewToWorld(CGPoint(x: bounds.maxX, y: bounds.maxY))
        return CGRect(x: tl.x, y: tl.y, width: br.x - tl.x, height: br.y - tl.y)
    }

    private func commitViewportToStore(deferToNextRunLoop: Bool = false) {
        guard let store else { return }
        if deferToNextRunLoop {
            hasDeferredViewportCommit = true
            let snapshot = viewport
            DispatchQueue.main.async { [weak self, weak store] in
                guard let self, let store else { return }
                self.hasDeferredViewportCommit = false
                self.isSyncingViewportToStore = true
                store.updateCanvasViewport(snapshot)
                self.isSyncingViewportToStore = false
            }
            return
        }
        isSyncingViewportToStore = true
        store.updateCanvasViewport(viewport)
        isSyncingViewportToStore = false
    }

    // MARK: - Smooth 180ms Cubic Ease-Out Animation Engine

    private func ensureAnimationTimerRunning() {
        guard animationTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stepAnimations()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    private func stopAnimationTimerIfIdle() {
        if viewportAnimation == nil && quickPeekFadeStartTime == nil {
            animationTimer?.invalidate()
            animationTimer = nil
        }
    }

    private func cancelViewportAnimation() {
        viewportAnimation = nil
        stopAnimationTimerIfIdle()
    }

    private func animateViewport(
        to target: CanvasViewportState,
        duration: CFTimeInterval = 0.18,
        deferStoreSync: Bool = false
    ) {
        guard duration > 0.001, bounds.width > 20, bounds.height > 20 else {
            cancelViewportAnimation()
            viewport = target
            commitViewportToStore(deferToNextRunLoop: deferStoreSync)
            needsDisplay = true
            return
        }

        viewportAnimation = ViewportAnimation(
            startViewport: viewport,
            targetViewport: target,
            startTime: CACurrentMediaTime(),
            duration: duration,
            deferStoreSync: deferStoreSync
        )
        ensureAnimationTimerRunning()
    }

    private func stepAnimations() {
        let now = CACurrentMediaTime()
        var needsRedraw = false

        if let anim = viewportAnimation {
            let rawT = (now - anim.startTime) / max(anim.duration, 0.001)
            if rawT >= 1.0 {
                viewport = anim.targetViewport
                viewportAnimation = nil
                commitViewportToStore(deferToNextRunLoop: anim.deferStoreSync)
                needsRedraw = true
            } else {
                let clampedT = min(max(rawT, 0.0), 1.0)
                // Smooth cubic ease-out: 1 - (1 - t)^3
                let u = 1.0 - pow(1.0 - clampedT, 3.0)
                let midX = Double(bounds.midX)
                let midY = Double(bounds.midY)

                let sZ = max(anim.startViewport.zoom, minZoom)
                let tZ = max(anim.targetViewport.zoom, minZoom)
                let sWX = (midX - anim.startViewport.offsetX) / sZ
                let sWY = (midY - anim.startViewport.offsetY) / sZ
                let tWX = (midX - anim.targetViewport.offsetX) / tZ
                let tWY = (midY - anim.targetViewport.offsetY) / tZ

                let currZ = exp(log(sZ) * (1.0 - u) + log(tZ) * u)
                let currWX = sWX + (tWX - sWX) * u
                let currWY = sWY + (tWY - sWY) * u

                viewport = CanvasViewportState(
                    offsetX: midX - currWX * currZ,
                    offsetY: midY - currWY * currZ,
                    zoom: currZ
                )
                needsRedraw = true
            }
        }

        if let fadeStart = quickPeekFadeStartTime {
            let rawT = (now - fadeStart) / 0.16
            if rawT >= 1.0 {
                quickPeekOpacity = 1.0
                quickPeekFadeStartTime = nil
            } else {
                let t = min(max(rawT, 0.0), 1.0)
                quickPeekOpacity = CGFloat(1.0 - pow(1.0 - t, 3.0))
            }
            needsRedraw = true
        }

        if needsRedraw {
            needsDisplay = true
        }
        stopAnimationTimerIfIdle()
    }

    // MARK: - Viewport Camera Operations

    private func clearManualNavigationState() {
        cancelViewportAnimation()
        zoomRestoreState = nil
    }

    private func zoomAt(viewPoint: CGPoint, factor: CGFloat) {
        guard factor.isFinite, factor > 0 else { return }
        clearManualNavigationState()
        let oldZoom = viewport.zoom
        let newZoom = min(max(oldZoom * Double(factor), minZoom), maxZoom)
        guard abs(newZoom - oldZoom) > 1e-6 else { return }

        let worldBefore = viewToWorld(viewPoint)
        viewport.zoom = newZoom
        viewport.offsetX = Double(viewPoint.x) - Double(worldBefore.x) * newZoom
        viewport.offsetY = Double(viewPoint.y) - Double(worldBefore.y) * newZoom

        commitViewportToStore()
        needsDisplay = true
    }

    private func computeFitViewport(for worldRect: CGRect, padding: CGFloat) -> CanvasViewportState {
        let availW = max(bounds.width - padding * 2, 40)
        let availH = max(bounds.height - padding * 2, 40)
        let scaleX = availW / max(worldRect.width, 1)
        let scaleY = availH / max(worldRect.height, 1)
        let targetZoom = min(max(Double(min(scaleX, scaleY)), minZoom), maxZoom)
        return CanvasViewportState(
            offsetX: Double(bounds.midX) - Double(worldRect.midX) * targetZoom,
            offsetY: Double(bounds.midY) - Double(worldRect.midY) * targetZoom,
            zoom: targetZoom
        )
    }

    public func fitSceneToViewport(
        padding: CGFloat = 56,
        deferStoreSync: Bool = false,
        animated: Bool = true
    ) {
        guard bounds.width > 20, bounds.height > 20 else {
            pendingFitScene = true
            return
        }
        pendingFitScene = false
        zoomRestoreState = nil

        let itemsToFit: [CanvasItem]
        if !selectedIDs.isEmpty {
            let sel = localItems.filter { selectedIDs.contains($0.id) }
            itemsToFit = sel.isEmpty ? localItems : sel
        } else {
            itemsToFit = localItems
        }

        let target: CanvasViewportState
        if let unionRect = boundingBox(for: itemsToFit) {
            target = computeFitViewport(for: unionRect, padding: padding)
        } else {
            target = CanvasViewportState(offsetX: 60, offsetY: 60, zoom: 1.0)
        }

        animateViewport(
            to: target,
            duration: animated ? zoomAnimationDuration : 0,
            deferStoreSync: deferStoreSync
        )
    }

    private func toggleDoubleClickZoom(for item: CanvasItem) {
        guard bounds.width > 20, bounds.height > 20 else { return }

        if let saved = zoomRestoreState, saved.itemID == item.id {
            zoomRestoreState = nil
            animateViewport(to: saved.previousViewport, duration: zoomAnimationDuration)
        } else {
            let baseViewport = viewportAnimation?.targetViewport ?? viewport
            zoomRestoreState = ZoomRestoreState(itemID: item.id, previousViewport: baseViewport)
            let target = computeFitViewport(for: transformedBoundingRect(of: item), padding: 48)
            animateViewport(to: target, duration: zoomAnimationDuration)
        }
    }

    private func resetZoomTo100(deferStoreSync: Bool = false, animated: Bool = true) {
        zoomRestoreState = nil
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let worldCenter = viewToWorld(center)
        let target = CanvasViewportState(
            offsetX: Double(center.x) - Double(worldCenter.x),
            offsetY: Double(center.y) - Double(worldCenter.y),
            zoom: 1.0
        )
        animateViewport(
            to: target,
            duration: animated ? zoomAnimationDuration : 0,
            deferStoreSync: deferStoreSync
        )
    }

    private func boundingBox(for items: [CanvasItem]) -> CGRect? {
        guard !items.isEmpty else { return nil }
        var acc: CGRect?
        for item in items {
            let r = transformedBoundingRect(of: item)
            acc = acc?.union(r) ?? r
        }
        return acc
    }

    // MARK: - Item Geometry, Handles & Hover Pill Hit Testing

    private func itemCornerWorldPoints(_ item: CanvasItem) -> [CornerHandle: CGPoint] {
        let cx = CGFloat(item.x + item.width * 0.5)
        let cy = CGFloat(item.y + item.height * 0.5)
        let rad = CGFloat(item.rotationDegrees * .pi / 180.0)
        let cosA = cos(rad)
        let sinA = sin(rad)
        let w = CGFloat(item.width)
        let h = CGFloat(item.height)

        var result: [CornerHandle: CGPoint] = [:]
        for corner in CornerHandle.allCases {
            let sign = corner.localSign()
            let lx = sign.x * w
            let ly = sign.y * h
            let wx = cx + lx * cosA - ly * sinA
            let wy = cy + lx * sinA + ly * cosA
            result[corner] = CGPoint(x: wx, y: wy)
        }
        return result
    }

    private func transformedBoundingRect(of item: CanvasItem) -> CGRect {
        let corners = itemCornerWorldPoints(item).values
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for p in corners {
            minX = min(minX, p.x)
            minY = min(minY, p.y)
            maxX = max(maxX, p.x)
            maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: max(maxX - minX, 1), height: max(maxY - minY, 1))
    }

    private func transformedScreenRect(of item: CanvasItem) -> CGRect {
        let worldBounds = transformedBoundingRect(of: item)
        let tl = worldToView(worldBounds.origin)
        let br = worldToView(CGPoint(x: worldBounds.maxX, y: worldBounds.maxY))
        return CGRect(x: tl.x, y: tl.y, width: br.x - tl.x, height: br.y - tl.y)
    }

    private func hoverMiniPillGeometry(for item: CanvasItem) -> (pillRect: CGRect, zoomRect: CGRect, removeRect: CGRect)? {
        let screenRect = transformedScreenRect(of: item)
        guard screenRect.width >= 68, screenRect.height >= 46, screenRect.intersects(bounds) else {
            return nil
        }

        let pillW: CGFloat = 60
        let pillH: CGFloat = 26
        let inset: CGFloat = 8
        let rawX = screenRect.maxX - pillW - inset
        let rawY = screenRect.minY + inset
        let clampedX = min(max(rawX, bounds.minX + 8), bounds.maxX - pillW - 8)
        let clampedY = min(max(rawY, bounds.minY + 8), bounds.maxY - pillH - 8)

        let pillRect = CGRect(x: clampedX, y: clampedY, width: pillW, height: pillH)
        let zoomRect = CGRect(x: pillRect.minX, y: pillRect.minY, width: pillW * 0.5, height: pillH)
        let removeRect = CGRect(x: pillRect.minX + pillW * 0.5, y: pillRect.minY, width: pillW * 0.5, height: pillH)
        return (pillRect, zoomRect, removeRect)
    }

    private func hitTestHoverMiniPill(at viewPoint: CGPoint) -> (item: CanvasItem, action: HoverMiniAction)? {
        guard quickPeekItemID == nil,
              store?.isColorPickerActive != true,
              case .none = interaction,
              !isSpacePressed,
              let hid = hoveredItemID,
              let item = localItems.first(where: { $0.id == hid }),
              let geo = hoverMiniPillGeometry(for: item),
              geo.pillRect.contains(viewPoint) else {
            return nil
        }
        if geo.zoomRect.contains(viewPoint) {
            return (item, .zoomToggle)
        }
        if geo.removeRect.contains(viewPoint) {
            return (item, .remove)
        }
        return nil
    }

    private func rotateHandleViewPoint(for item: CanvasItem) -> CGPoint {
        let cx = CGFloat(item.x + item.width * 0.5)
        let cy = CGFloat(item.y + item.height * 0.5)
        let rad = CGFloat(item.rotationDegrees * .pi / 180.0)
        let cosA = cos(rad)
        let sinA = sin(rad)
        let halfH = CGFloat(item.height) * 0.5
        let topMidWorld = CGPoint(
            x: cx - (-halfH) * sinA,
            y: cy + (-halfH) * cosA
        )
        let topMidView = worldToView(topMidWorld)
        return CGPoint(
            x: topMidView.x + sinA * rotateHandleOffset,
            y: topMidView.y - cosA * rotateHandleOffset
        )
    }

    private func worldPointToItemLocal(_ worldPoint: CGPoint, item: CanvasItem) -> CGPoint {
        let cx = CGFloat(item.x + item.width * 0.5)
        let cy = CGFloat(item.y + item.height * 0.5)
        let dx = worldPoint.x - cx
        let dy = worldPoint.y - cy
        let rad = CGFloat(-item.rotationDegrees * .pi / 180.0)
        let cosA = cos(rad)
        let sinA = sin(rad)
        return CGPoint(
            x: dx * cosA - dy * sinA,
            y: dx * sinA + dy * cosA
        )
    }

    private func hitTestItem(atViewPoint viewPoint: CGPoint) -> CanvasItem? {
        let worldPt = viewToWorld(viewPoint)
        let sortedTopFirst = localItems.sorted { $0.zIndex > $1.zIndex }
        for item in sortedTopFirst {
            let local = worldPointToItemLocal(worldPt, item: item)
            if abs(local.x) <= CGFloat(item.width) * 0.5 && abs(local.y) <= CGFloat(item.height) * 0.5 {
                return item
            }
        }
        return nil
    }

    private func hitTestHandles(atViewPoint viewPoint: CGPoint) -> (item: CanvasItem, corner: CornerHandle?, isRotate: Bool)? {
        guard selectedIDs.count == 1,
              let singleID = selectedIDs.first,
              let item = localItems.first(where: { $0.id == singleID }),
              !item.isLocked else {
            return nil
        }

        let rotPt = rotateHandleViewPoint(for: item)
        if hypot(viewPoint.x - rotPt.x, viewPoint.y - rotPt.y) <= handleHitRadius + 2 {
            return (item, nil, true)
        }

        let corners = itemCornerWorldPoints(item)
        for corner in CornerHandle.allCases {
            if let wp = corners[corner] {
                let vp = worldToView(wp)
                if hypot(viewPoint.x - vp.x, viewPoint.y - vp.y) <= handleHitRadius {
                    return (item, corner, false)
                }
            }
        }
        return nil
    }

    // MARK: - Quick Peek Geometry & Controls

    private func activeQuickPeekItem() -> CanvasItem? {
        guard let id = quickPeekItemID else { return nil }
        return localItems.first(where: { $0.id == id })
    }

    private func quickPeekFitScale(for item: CanvasItem, image: CGImage?) -> CGFloat {
        let availW = max(bounds.width - 112, 80)
        let availH = max(bounds.height - 132, 80)
        let imgW = max(CGFloat(image?.width ?? Int(item.naturalWidth)), 1)
        let imgH = max(CGFloat(image?.height ?? Int(item.naturalHeight)), 1)
        return min(availW / imgW, availH / imgH)
    }

    private func quickPeekImageDrawRect(for item: CanvasItem, image: CGImage?) -> CGRect {
        let imgW = max(CGFloat(image?.width ?? Int(item.naturalWidth)), 1)
        let imgH = max(CGFloat(image?.height ?? Int(item.naturalHeight)), 1)
        let fitS = quickPeekFitScale(for: item, image: image)
        let popScale = 0.96 + 0.04 * quickPeekOpacity
        let scale = fitS * quickPeekZoom * popScale
        let w = imgW * scale
        let h = imgH * scale
        let cx = bounds.midX + quickPeekPan.x
        let cy = bounds.midY + 8 + quickPeekPan.y
        return CGRect(x: cx - w * 0.5, y: cy - h * 0.5, width: w, height: h)
    }

    private func quickPeekCloseButtonRect() -> CGRect {
        CGRect(x: bounds.maxX - 48, y: 18, width: 32, height: 32)
    }

    private func applyQuickPeekZoom(factor: CGFloat, at viewPoint: CGPoint) {
        guard factor.isFinite, factor > 0 else { return }
        let oldZoom = quickPeekZoom
        let newZoom = min(max(oldZoom * factor, 0.5), 24.0)
        let ratio = newZoom / max(oldZoom, 0.0001)
        let relX = viewPoint.x - bounds.midX
        let relY = viewPoint.y - (bounds.midY + 8)
        quickPeekPan.x = relX - (relX - quickPeekPan.x) * ratio
        quickPeekPan.y = relY - (relY - quickPeekPan.y) * ratio
        quickPeekZoom = newZoom
        if newZoom <= 1.02 {
            quickPeekPan.x *= 0.85
            quickPeekPan.y *= 0.85
        }
        needsDisplay = true
    }

    private func toggleQuickPeek100OrFit(at viewPoint: CGPoint, item: CanvasItem, image: CGImage?) {
        if quickPeekZoom > 1.05 {
            quickPeekZoom = 1.0
            quickPeekPan = .zero
            needsDisplay = true
        } else {
            let backingScale = window?.backingScaleFactor ?? 2.0
            let fitS = quickPeekFitScale(for: item, image: image)
            let actualPixelScale = 1.0 / max(backingScale, 1.0)
            let targetMult = max(actualPixelScale / max(fitS, 0.001), 2.2)
            let factor = min(targetMult, 24.0) / max(quickPeekZoom, 0.001)
            applyQuickPeekZoom(factor: factor, at: viewPoint)
        }
    }

    // MARK: - LOD Image Loading & Caching

    private func imageForDrawing(item: CanvasItem, renderedPixels: CGFloat, grayscale: Bool) -> CGImage? {
        let desiredLOD = ImageLOD.bucket(forRenderedPixels: renderedPixels)
        let targetKey = CacheKey(sourceKey: item.source.canonicalKey, lod: desiredLOD, grayscale: grayscale)
        if let hit = imageCache[targetKey] {
            return hit
        }

        requestImageLoad(item: item, lod: desiredLOD, grayscale: grayscale)

        for fallbackLOD in [ImageLOD.full, ImageLOD.medium, ImageLOD.low] where fallbackLOD != desiredLOD {
            let key = CacheKey(sourceKey: item.source.canonicalKey, lod: fallbackLOD, grayscale: grayscale)
            if let hit = imageCache[key] {
                return hit
            }
        }
        if grayscale {
            for fallbackLOD in [desiredLOD, ImageLOD.full, ImageLOD.medium, ImageLOD.low] {
                let key = CacheKey(sourceKey: item.source.canonicalKey, lod: fallbackLOD, grayscale: false)
                if let hit = imageCache[key] {
                    return hit
                }
            }
        }
        return nil
    }

    private func requestImageLoad(item: CanvasItem, lod: ImageLOD, grayscale: Bool) {
        let key = CacheKey(sourceKey: item.source.canonicalKey, lod: lod, grayscale: grayscale)
        guard !inFlightLoads.contains(key) else { return }
        inFlightLoads.insert(key)

        let loader = store?.imageLoader ?? ImageLoaderService.shared
        let itemSnapshot = item

        Task { [weak self] in
            guard let colorCG = await loader.loadCGImage(for: itemSnapshot, maxPixelSize: lod.maxPixelSize) else {
                await MainActor.run {
                    _ = self?.inFlightLoads.remove(key)
                }
                return
            }

            let finalCG: CGImage
            if grayscale {
                finalCG = await Task.detached(priority: .userInitiated) {
                    loader.makeGrayscaleImage(from: colorCG) ?? colorCG
                }.value
            } else {
                finalCG = colorCG
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.inFlightLoads.remove(key)
                let colorKey = CacheKey(sourceKey: itemSnapshot.source.canonicalKey, lod: lod, grayscale: false)
                self.imageCache[colorKey] = colorCG
                if grayscale {
                    self.imageCache[key] = finalCG
                }
                self.needsDisplay = true
            }
        }
    }

    // MARK: - Eyedropper Sampling

    private func sampleColor(atViewPoint viewPoint: CGPoint) {
        guard let store, store.isColorPickerActive else { return }

        // Sample directly from Quick Peek overlay if active
        if let peekItem = activeQuickPeekItem() {
            let sourceKey = peekItem.source.canonicalKey
            let colorCG = imageCache[CacheKey(sourceKey: sourceKey, lod: .full, grayscale: false)]
                ?? imageCache[CacheKey(sourceKey: sourceKey, lod: .medium, grayscale: false)]
                ?? imageCache[CacheKey(sourceKey: sourceKey, lod: .low, grayscale: false)]
            guard let cg = colorCG else { return }
            let drawRect = quickPeekImageDrawRect(for: peekItem, image: cg)
            guard drawRect.contains(viewPoint), drawRect.width > 0, drawRect.height > 0 else { return }
            var u = (viewPoint.x - drawRect.minX) / drawRect.width
            var v = (viewPoint.y - drawRect.minY) / drawRect.height
            if peekItem.flipHorizontal { u = 1.0 - u }
            if peekItem.flipVertical { v = 1.0 - v }
            if let picked = store.imageLoader.sampleColor(in: cg, atNormalizedPoint: CGPoint(x: u, y: v)) {
                store.setPickedColor(picked)
            }
            return
        }

        guard let item = hitTestItem(atViewPoint: viewPoint) else { return }

        let worldPt = viewToWorld(viewPoint)
        let local = worldPointToItemLocal(worldPt, item: item)
        var u = (local.x + CGFloat(item.width) * 0.5) / max(CGFloat(item.width), 1)
        var v = (local.y + CGFloat(item.height) * 0.5) / max(CGFloat(item.height), 1)
        if item.flipHorizontal { u = 1.0 - u }
        if item.flipVertical { v = 1.0 - v }
        guard u >= 0, u <= 1, v >= 0, v <= 1 else { return }

        let normPt = CGPoint(x: u, y: v)
        let sourceKey = item.source.canonicalKey
        let colorCG = imageCache[CacheKey(sourceKey: sourceKey, lod: .full, grayscale: false)]
            ?? imageCache[CacheKey(sourceKey: sourceKey, lod: .medium, grayscale: false)]
            ?? imageCache[CacheKey(sourceKey: sourceKey, lod: .low, grayscale: false)]

        if let cg = colorCG,
           let picked = store.imageLoader.sampleColor(in: cg, atNormalizedPoint: normPt) {
            store.setPickedColor(picked)
        }
    }

    // MARK: - Drawing

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: bounds)

        let isDark = CanvasDrawingHelpers.isDarkAppearance(for: self)

        // 1. Studio background
        CanvasDrawingHelpers.studioBackgroundColor(isDark: isDark).setFill()
        bounds.fill()

        // 2. Adaptive studio grid
        if store?.settings.showCanvasGrid ?? true {
            drawAdaptiveGrid(in: ctx, isDark: isDark)
        }

        // 3. Empty state or Canvas items
        let grayscale = store?.isGrayscalePreview ?? false
        if localItems.isEmpty {
            CanvasDrawingHelpers.drawEmptyState(
                in: bounds,
                symbolName: "rectangle.3.group",
                title: L10n.shared.t("canvas.empty.title"),
                subtitle: L10n.shared.t("canvas.empty.subtitle"),
                isDark: isDark
            )
        } else {
            let visWorld = visibleWorldRect().insetBy(dx: -40, dy: -40)
            let backingScale = window?.backingScaleFactor ?? 2.0
            let sortedItems = localItems.sorted { $0.zIndex < $1.zIndex }

            for item in sortedItems {
                let itemBounds = transformedBoundingRect(of: item)
                guard itemBounds.intersects(visWorld) else { continue }
                drawCanvasItem(item, in: ctx, backingScale: backingScale, grayscale: grayscale, isDark: isDark)
            }

            // 4. Selection outlines & transform handles
            drawSelectionChrome(in: ctx, isDark: isDark)

            // 5. Hover mini action pill (1:1 zoom-fit/restore & remove)
            if quickPeekItemID == nil,
               store?.isColorPickerActive != true,
               case .none = interaction,
               !isSpacePressed,
               let hid = hoveredItemID,
               let hoveredItem = localItems.first(where: { $0.id == hid }) {
                drawHoverMiniActionPill(for: hoveredItem, in: ctx)
            }
        }

        // 6. Rubber-band marquee rectangle
        if case .marquee(let startPt, let currPt, _, _) = interaction {
            let marqueeRect = CGRect(
                x: min(startPt.x, currPt.x),
                y: min(startPt.y, currPt.y),
                width: abs(currPt.x - startPt.x),
                height: abs(currPt.y - startPt.y)
            )
            NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
            marqueeRect.fill()
            NSColor.controlAccentColor.withAlphaComponent(0.85).setStroke()
            let path = NSBezierPath(rect: marqueeRect.insetBy(dx: 0.5, dy: 0.5))
            path.lineWidth = 1.2
            path.stroke()
        }

        // 7. Drag-and-drop active border highlight
        if isDropHighlighted {
            let insetRect = bounds.insetBy(dx: 6, dy: 6)
            let path = NSBezierPath(roundedRect: insetRect, xRadius: 10, yRadius: 10)
            NSColor.controlAccentColor.withAlphaComponent(0.08).setFill()
            path.fill()
            NSColor.controlAccentColor.withAlphaComponent(0.85).setStroke()
            path.lineWidth = 2.5
            path.setLineDash([8, 6], count: 2, phase: 0)
            path.stroke()
        }

        // 8. Live rotation degree badge
        if let deg = activeRotateHUDDegrees, let cursor = hoverPoint {
            let text = String(format: "%.1f deg", deg)
            CanvasDrawingHelpers.drawStudioBadge(
                text: text,
                at: CGPoint(x: cursor.x + 16, y: cursor.y - 28),
                accentColor: NSColor.controlAccentColor,
                isDark: isDark
            )
        }

        // 9. Canvas Quick Peek overlay
        if let peekItem = activeQuickPeekItem() {
            drawQuickPeekOverlay(for: peekItem, in: ctx, grayscale: grayscale)
        }

        // 10. Eyedropper HUD (drawn above Quick Peek too)
        if store?.isColorPickerActive == true, let cursor = hoverPoint {
            CanvasDrawingHelpers.drawEyedropperHUD(
                at: cursor,
                in: bounds,
                pickedColor: store?.pickedColor
            )
        }
    }

    private func drawAdaptiveGrid(in ctx: CGContext, isDark: Bool) {
        let zoom = CGFloat(viewport.zoom)
        var stepWorld: CGFloat = 40.0
        while stepWorld * zoom < 24.0 { stepWorld *= 2.0 }
        while stepWorld * zoom > 96.0 { stepWorld *= 0.5 }

        let majorEvery = 4
        let vis = visibleWorldRect()
        let startCol = Int(floor(vis.minX / stepWorld))
        let endCol = Int(ceil(vis.maxX / stepWorld))
        let startRow = Int(floor(vis.minY / stepWorld))
        let endRow = Int(ceil(vis.maxY / stepWorld))

        let minorColor = isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.035).cgColor
            : NSColor(calibratedWhite: 0.0, alpha: 0.045).cgColor
        let majorColor = isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.075).cgColor
            : NSColor(calibratedWhite: 0.0, alpha: 0.095).cgColor

        ctx.saveGState()
        ctx.setLineWidth(1.0)

        ctx.beginPath()
        for col in startCol...endCol where col % majorEvery != 0 {
            let x = floor(worldToView(CGPoint(x: CGFloat(col) * stepWorld, y: 0)).x) + 0.5
            ctx.move(to: CGPoint(x: x, y: bounds.minY))
            ctx.addLine(to: CGPoint(x: x, y: bounds.maxY))
        }
        for row in startRow...endRow where row % majorEvery != 0 {
            let y = floor(worldToView(CGPoint(x: 0, y: CGFloat(row) * stepWorld)).y) + 0.5
            ctx.move(to: CGPoint(x: bounds.minX, y: y))
            ctx.addLine(to: CGPoint(x: bounds.maxX, y: y))
        }
        ctx.setStrokeColor(minorColor)
        ctx.strokePath()

        ctx.beginPath()
        for col in startCol...endCol where col % majorEvery == 0 {
            let x = floor(worldToView(CGPoint(x: CGFloat(col) * stepWorld, y: 0)).x) + 0.5
            ctx.move(to: CGPoint(x: x, y: bounds.minY))
            ctx.addLine(to: CGPoint(x: x, y: bounds.maxY))
        }
        for row in startRow...endRow where row % majorEvery == 0 {
            let y = floor(worldToView(CGPoint(x: 0, y: CGFloat(row) * stepWorld)).y) + 0.5
            ctx.move(to: CGPoint(x: bounds.minX, y: y))
            ctx.addLine(to: CGPoint(x: bounds.maxX, y: y))
        }
        ctx.setStrokeColor(majorColor)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawCanvasItem(
        _ item: CanvasItem,
        in ctx: CGContext,
        backingScale: CGFloat,
        grayscale: Bool,
        isDark: Bool
    ) {
        let z = CGFloat(viewport.zoom)
        let viewW = CGFloat(item.width) * z
        let viewH = CGFloat(item.height) * z
        let centerView = worldToView(item.center)
        let viewRect = CGRect(
            x: centerView.x - viewW * 0.5,
            y: centerView.y - viewH * 0.5,
            width: viewW,
            height: viewH
        )

        ctx.saveGState()
        ctx.translateBy(x: centerView.x, y: centerView.y)
        if item.rotationDegrees != 0 {
            ctx.rotate(by: CGFloat(item.rotationDegrees * .pi / 180.0))
        }
        let localRect = CGRect(x: -viewW * 0.5, y: -viewH * 0.5, width: viewW, height: viewH)
        ctx.setShadow(
            offset: CGSize(width: 0, height: 6),
            blur: 14,
            color: NSColor.black.withAlphaComponent(isDark ? 0.45 : 0.18).cgColor
        )
        let placeholderFill = isDark
            ? NSColor(calibratedRed: 0.14, green: 0.15, blue: 0.18, alpha: 1.0).cgColor
            : NSColor(calibratedRed: 0.85, green: 0.87, blue: 0.90, alpha: 1.0).cgColor
        ctx.setFillColor(placeholderFill)
        ctx.fill(localRect)
        ctx.restoreGState()

        let maxRenderedPx = max(viewW, viewH) * backingScale
        if let cgImage = imageForDrawing(item: item, renderedPixels: maxRenderedPx, grayscale: grayscale) {
            let quality: CGInterpolationQuality = z >= 3.0 ? .none : .high
            CanvasDrawingHelpers.drawFlippedCGImage(
                cgImage,
                in: viewRect,
                context: ctx,
                rotationDegrees: item.rotationDegrees,
                flipHorizontal: item.flipHorizontal,
                flipVertical: item.flipVertical,
                opacity: item.opacity,
                interpolation: quality
            )
        }
    }

    private func drawSelectionChrome(in ctx: CGContext, isDark: Bool) {
        let selectedItems = localItems.filter { selectedIDs.contains($0.id) }
        guard !selectedItems.isEmpty else { return }

        let accent = NSColor.controlAccentColor
        let z = CGFloat(viewport.zoom)

        for item in selectedItems {
            let viewW = CGFloat(item.width) * z
            let viewH = CGFloat(item.height) * z
            let centerView = worldToView(item.center)

            ctx.saveGState()
            ctx.translateBy(x: centerView.x, y: centerView.y)
            if item.rotationDegrees != 0 {
                ctx.rotate(by: CGFloat(item.rotationDegrees * .pi / 180.0))
            }
            let localRect = CGRect(x: -viewW * 0.5, y: -viewH * 0.5, width: viewW, height: viewH)
            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(1.8)
            ctx.stroke(localRect)
            ctx.restoreGState()
        }

        if selectedItems.count == 1, let single = selectedItems.first, !single.isLocked {
            let corners = itemCornerWorldPoints(single)
            let rotViewPt = rotateHandleViewPoint(for: single)

            let rad = CGFloat(single.rotationDegrees * .pi / 180.0)
            let topMidWorld = CGPoint(
                x: single.center.x - (-CGFloat(single.height) * 0.5) * sin(rad),
                y: single.center.y + (-CGFloat(single.height) * 0.5) * cos(rad)
            )
            let topMidView = worldToView(topMidWorld)

            ctx.saveGState()
            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(1.5)
            ctx.move(to: topMidView)
            ctx.addLine(to: rotViewPt)
            ctx.strokePath()

            let rotRect = CGRect(x: rotViewPt.x - 5.5, y: rotViewPt.y - 5.5, width: 11, height: 11)
            ctx.setFillColor(isDark ? NSColor(calibratedWhite: 0.14, alpha: 1).cgColor : NSColor.white.cgColor)
            ctx.fillEllipse(in: rotRect)
            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(1.8)
            ctx.strokeEllipse(in: rotRect)

            for corner in CornerHandle.allCases {
                guard let wp = corners[corner] else { continue }
                let vp = worldToView(wp)
                let hRect = CGRect(
                    x: vp.x - handleVisualRadius,
                    y: vp.y - handleVisualRadius,
                    width: handleVisualRadius * 2,
                    height: handleVisualRadius * 2
                )
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(hRect)
                ctx.setStrokeColor(accent.cgColor)
                ctx.setLineWidth(1.6)
                ctx.stroke(hRect)
            }
            ctx.restoreGState()
        }
    }

    private func drawHoverMiniActionPill(for item: CanvasItem, in ctx: CGContext) {
        guard let geo = hoverMiniPillGeometry(for: item) else { return }

        ctx.saveGState()
        let radius = geo.pillRect.height * 0.5
        let pillPath = NSBezierPath(roundedRect: geo.pillRect, xRadius: radius, yRadius: radius)

        ctx.setShadow(
            offset: CGSize(width: 0, height: 3),
            blur: 8,
            color: NSColor.black.withAlphaComponent(0.45).cgColor
        )
        NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.12, alpha: 0.86).setFill()
        pillPath.fill()
        ctx.restoreGState()

        // Button hover fills clipped to capsule
        ctx.saveGState()
        pillPath.addClip()
        if hoveredMiniAction == .zoomToggle {
            NSColor.white.withAlphaComponent(0.18).setFill()
            geo.zoomRect.fill()
        } else if hoveredMiniAction == .remove {
            NSColor.systemRed.withAlphaComponent(0.36).setFill()
            geo.removeRect.fill()
        }

        // Subtle center divider
        let divX = floor(geo.pillRect.midX) + 0.5
        NSColor.white.withAlphaComponent(0.14).setStroke()
        let divPath = NSBezierPath()
        divPath.move(to: CGPoint(x: divX, y: geo.pillRect.minY + 5))
        divPath.line(to: CGPoint(x: divX, y: geo.pillRect.maxY - 5))
        divPath.lineWidth = 1.0
        divPath.stroke()
        ctx.restoreGState()

        // Hairline border
        NSColor.white.withAlphaComponent(0.18).setStroke()
        pillPath.lineWidth = 1.0
        pillPath.stroke()

        // 1:1 / Restore SF Symbol
        let isZoomedThisItem = (zoomRestoreState?.itemID == item.id)
        let zoomSymbolName = isZoomedThisItem ? "arrow.down.right.and.arrow.up.left" : "1.magnifyingglass"
        if let sym = NSImage(
            systemSymbolName: zoomSymbolName,
            accessibilityDescription: L10n.shared.t("canvas.toolbar.fitScene")
        )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)) {
            let tint = hoveredMiniAction == .zoomToggle
                ? NSColor(calibratedRed: 0.40, green: 0.84, blue: 1.0, alpha: 1.0)
                : NSColor.white.withAlphaComponent(0.92)
            let tinted = CanvasDrawingHelpers.tintedImage(sym, color: tint)
            let s = tinted.size
            tinted.draw(in: CGRect(
                x: geo.zoomRect.midX - s.width * 0.5,
                y: geo.zoomRect.midY - s.height * 0.5,
                width: s.width,
                height: s.height
            ))
        }

        // Remove (xmark) SF Symbol
        if let sym = NSImage(
            systemSymbolName: "xmark",
            accessibilityDescription: L10n.shared.t("canvas.menu.removeFromCanvas")
        )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11.0, weight: .bold)) {
            let tint = hoveredMiniAction == .remove
                ? NSColor(calibratedRed: 1.0, green: 0.48, blue: 0.46, alpha: 1.0)
                : NSColor.white.withAlphaComponent(0.88)
            let tinted = CanvasDrawingHelpers.tintedImage(sym, color: tint)
            let s = tinted.size
            tinted.draw(in: CGRect(
                x: geo.removeRect.midX - s.width * 0.5,
                y: geo.removeRect.midY - s.height * 0.5,
                width: s.width,
                height: s.height
            ))
        }
    }

    private func drawQuickPeekOverlay(for item: CanvasItem, in ctx: CGContext, grayscale: Bool) {
        let alpha = quickPeekOpacity

        // 1. Dimmed studio backdrop
        NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.07, alpha: 0.80 * alpha).setFill()
        bounds.fill()

        // 2. Centered maximized image
        let backingScale = window?.backingScaleFactor ?? 2.0
        let maxSidePx = max(bounds.width, bounds.height) * backingScale * quickPeekZoom
        let cg = imageForDrawing(item: item, renderedPixels: max(maxSidePx, 1600), grayscale: grayscale)
        let drawRect = quickPeekImageDrawRect(for: item, image: cg)

        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.setShadow(
            offset: CGSize(width: 0, height: 14),
            blur: 32,
            color: NSColor.black.withAlphaComponent(0.65).cgColor
        )
        NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.14, alpha: 1.0).setFill()
        drawRect.fill()
        ctx.restoreGState()

        if let cg {
            let quality: CGInterpolationQuality = quickPeekZoom >= 3.5 ? .none : .high
            CanvasDrawingHelpers.drawFlippedCGImage(
                cg,
                in: drawRect,
                context: ctx,
                rotationDegrees: item.rotationDegrees,
                flipHorizontal: item.flipHorizontal,
                flipVertical: item.flipVertical,
                opacity: Double(alpha),
                interpolation: quality
            )
        }

        // Crisp hairline border around Quick Peek frame
        ctx.saveGState()
        ctx.setAlpha(alpha)
        NSColor.white.withAlphaComponent(0.18).setStroke()
        let border = NSBezierPath(rect: drawRect.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1.0
        border.stroke()
        ctx.restoreGState()

        // 3. Top-center title + hint pill
        let hintText = L10n.shared.t("canvas.quickPeek.hint")
        let trimmedName = item.displayName.count > 36
            ? String(item.displayName.prefix(34)) + "..."
            : item.displayName
        let pillText = "\(trimmedName)   |   \(hintText)"
        let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
        let pillW = (pillText as NSString).size(withAttributes: [.font: font]).width + 34
        let badgeX = max((bounds.width - pillW) * 0.5, 16)
        ctx.saveGState()
        ctx.setAlpha(alpha)
        CanvasDrawingHelpers.drawStudioBadge(
            text: pillText,
            at: CGPoint(x: badgeX, y: 18),
            accentColor: NSColor(calibratedRed: 0.25, green: 0.72, blue: 0.98, alpha: 1.0),
            isDark: true
        )

        // 4. Top-right circular close button
        let closeRect = quickPeekCloseButtonRect()
        let closePath = NSBezierPath(ovalIn: closeRect)
        let closeBg = isHoveringQuickPeekClose
            ? NSColor(calibratedRed: 0.22, green: 0.24, blue: 0.30, alpha: 0.95)
            : NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.13, alpha: 0.88)
        closeBg.setFill()
        closePath.fill()
        NSColor.white.withAlphaComponent(0.22).setStroke()
        closePath.lineWidth = 1.0
        closePath.stroke()

        if let sym = NSImage(
            systemSymbolName: "xmark",
            accessibilityDescription: L10n.shared.t("canvas.quickPeek.close")
        )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .bold)) {
            let tinted = CanvasDrawingHelpers.tintedImage(sym, color: .white)
            let s = tinted.size
            tinted.draw(in: CGRect(
                x: closeRect.midX - s.width * 0.5,
                y: closeRect.midY - s.height * 0.5,
                width: s.width,
                height: s.height
            ))
        }
        ctx.restoreGState()
    }

    // MARK: - Trackpad & Mouse Gestures

    public override func scrollWheel(with event: NSEvent) {
        cancelPendingRightTapMenu()
        let preset = store?.settings.gesturePreset ?? .macNative
        let invert = store?.settings.invertZoom ?? false
        let isTrackpad = event.hasPreciseScrollingDeltas
        let cursor = convert(event.locationInWindow, from: nil)

        // Quick Peek pan/zoom takes priority when active
        if quickPeekItemID != nil {
            if isTrackpad {
                if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) || preset == .classicWheel {
                    let sign: CGFloat = invert ? -1.0 : 1.0
                    applyQuickPeekZoom(factor: exp(event.scrollingDeltaY * 0.008 * sign), at: cursor)
                } else if quickPeekZoom > 1.02 {
                    quickPeekPan.x += event.scrollingDeltaX
                    quickPeekPan.y += event.scrollingDeltaY
                    needsDisplay = true
                }
            } else {
                let raw = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY * 10.0
                let clamped = min(max(raw, -40), 40)
                let sign: CGFloat = invert ? -1.0 : 1.0
                applyQuickPeekZoom(factor: exp(clamped * 0.025 * sign), at: cursor)
            }
            return
        }

        switch preset {
        case .macNative, .modeAdaptive:
            if isTrackpad {
                if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
                    let sign: CGFloat = invert ? -1.0 : 1.0
                    let factor = exp(event.scrollingDeltaY * 0.008 * sign)
                    zoomAt(viewPoint: cursor, factor: factor)
                } else {
                    clearManualNavigationState()
                    viewport.offsetX += Double(event.scrollingDeltaX)
                    viewport.offsetY += Double(event.scrollingDeltaY)
                    commitViewportToStore()
                    needsDisplay = true
                }
            } else {
                let rawDelta = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY * 10.0
                let clamped = min(max(rawDelta, -40), 40)
                let sign: CGFloat = invert ? -1.0 : 1.0
                let factor = exp(clamped * 0.025 * sign)
                zoomAt(viewPoint: cursor, factor: factor)
            }

        case .classicWheel:
            if event.modifierFlags.contains(.shift) {
                clearManualNavigationState()
                viewport.offsetX += Double(event.scrollingDeltaX)
                viewport.offsetY += Double(event.scrollingDeltaY)
                commitViewportToStore()
                needsDisplay = true
            } else {
                let rawDelta = isTrackpad
                    ? event.scrollingDeltaY * 0.45
                    : (event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY * 10.0)
                let clamped = min(max(rawDelta, -40), 40)
                let sign: CGFloat = invert ? -1.0 : 1.0
                let factor = exp(clamped * 0.02 * sign)
                zoomAt(viewPoint: cursor, factor: factor)
            }
        }
    }

    public override func magnify(with event: NSEvent) {
        cancelPendingRightTapMenu()
        let invert = store?.settings.invertZoom ?? false
        let sign: CGFloat = invert ? -1.0 : 1.0
        let factor = exp(event.magnification * sign)
        let cursor = convert(event.locationInWindow, from: nil)

        if quickPeekItemID != nil {
            applyQuickPeekZoom(factor: factor, at: cursor)
            return
        }
        zoomAt(viewPoint: cursor, factor: factor)
    }

    public override func rotate(with event: NSEvent) {
        guard quickPeekItemID == nil,
              let store,
              store.settings.enableTwoFingerRotate,
              !selectedIDs.isEmpty else {
            return
        }

        if event.phase == .began {
            isRotatingWithTrackpad = true
            zoomRestoreState = nil
        }

        let deltaCW = -Double(event.rotation)
        if abs(deltaCW) > 0.001 {
            for idx in localItems.indices where selectedIDs.contains(localItems[idx].id) && !localItems[idx].isLocked {
                localItems[idx].rotationDegrees = (localItems[idx].rotationDegrees + deltaCW)
                    .truncatingRemainder(dividingBy: 360.0)
                activeRotateHUDDegrees = localItems[idx].rotationDegrees
            }
            needsDisplay = true
        }

        if event.phase == .ended || event.phase == .cancelled {
            isRotatingWithTrackpad = false
            activeRotateHUDDegrees = nil
            let finalRotations = Dictionary(uniqueKeysWithValues: localItems.map { ($0.id, $0.rotationDegrees) })
            store.commitCanvasMutation(recordUndo: true) { doc in
                for i in doc.items.indices {
                    if let rot = finalRotations[doc.items[i].id] {
                        doc.items[i].rotationDegrees = rot
                    }
                }
            }
            needsDisplay = true
        }
    }

    // MARK: - Mouse Events

    public override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt

        if store?.isColorPickerActive == true {
            sampleColor(atViewPoint: pt)
            needsDisplay = true
            updateCursor()
            return
        }

        if quickPeekItemID != nil {
            let overClose = quickPeekCloseButtonRect().contains(pt)
            if overClose != isHoveringQuickPeekClose {
                isHoveringQuickPeekClose = overClose
                needsDisplay = true
            }
            updateCursor()
            return
        }

        // Update hovered item & mini action pill state
        let prevHoveredItem = hoveredItemID
        let prevHoveredAction = hoveredMiniAction

        if let pillHit = hitTestHoverMiniPill(at: pt) {
            hoveredItemID = pillHit.item.id
            hoveredMiniAction = pillHit.action
        } else if let hit = hitTestItem(atViewPoint: pt) {
            hoveredItemID = hit.id
            hoveredMiniAction = nil
        } else {
            hoveredItemID = nil
            hoveredMiniAction = nil
        }

        if hoveredItemID != prevHoveredItem || hoveredMiniAction != prevHoveredAction {
            needsDisplay = true
        }
        updateCursor()
    }

    public override func mouseExited(with event: NSEvent) {
        hoverPoint = nil
        let hadHover = (hoveredItemID != nil || hoveredMiniAction != nil || isHoveringQuickPeekClose)
        hoveredItemID = nil
        hoveredMiniAction = nil
        isHoveringQuickPeekClose = false
        NSCursor.arrow.set()
        if hadHover || store?.isColorPickerActive == true {
            needsDisplay = true
        }
    }

    public override func selectAll(_ sender: Any?) {
        guard quickPeekItemID == nil else { return }
        selectedIDs = Set(localItems.map(\.id))
        store?.selectedCanvasItemIDs = selectedIDs
        needsDisplay = true
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        cancelPendingRightTapMenu()
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt

        // Eyedropper mode click samples color and keeps focus
        if store?.isColorPickerActive == true {
            sampleColor(atViewPoint: pt)
            needsDisplay = true
            return
        }

        // Quick Peek overlay click handling
        if let peekItem = activeQuickPeekItem() {
            if quickPeekCloseButtonRect().contains(pt) {
                store?.dismissCanvasQuickPeek()
                return
            }
            let cg = imageCache[CacheKey(sourceKey: peekItem.source.canonicalKey, lod: .full, grayscale: false)]
                ?? imageCache[CacheKey(sourceKey: peekItem.source.canonicalKey, lod: .medium, grayscale: false)]
            let drawRect = quickPeekImageDrawRect(for: peekItem, image: cg)
            if !drawRect.contains(pt) {
                store?.dismissCanvasQuickPeek()
                return
            }
            if event.clickCount == 2 {
                toggleQuickPeek100OrFit(at: pt, item: peekItem, image: cg)
                return
            }
            if quickPeekZoom > 1.02 {
                isDraggingQuickPeek = true
                lastQuickPeekDragPoint = pt
                updateCursor()
            }
            return
        }

        // Space + Left Drag -> pan canvas
        if isSpacePressed {
            clearManualNavigationState()
            spaceDidPan = true
            interaction = .panning(lastViewPoint: pt)
            updateCursor()
            return
        }

        // Hover Mini Action Pill hit test (1:1 zoom toggle & X remove)
        if let pillHit = hitTestHoverMiniPill(at: pt) {
            switch pillHit.action {
            case .zoomToggle:
                selectedIDs = [pillHit.item.id]
                store?.selectedCanvasItemIDs = selectedIDs
                toggleDoubleClickZoom(for: pillHit.item)
            case .remove:
                hoveredItemID = nil
                hoveredMiniAction = nil
                if zoomRestoreState?.itemID == pillHit.item.id {
                    zoomRestoreState = nil
                }
                store?.removeCanvasItems(ids: [pillHit.item.id])
            }
            needsDisplay = true
            return
        }

        // Single-finger double-click: 180ms smooth zoom-fit <-> restore on item, or smooth fit scene on background
        if event.clickCount == 2 {
            if let hit = hitTestItem(atViewPoint: pt) {
                selectedIDs = [hit.id]
                store?.selectedCanvasItemIDs = selectedIDs
                toggleDoubleClickZoom(for: hit)
            } else {
                fitSceneToViewport(animated: true)
            }
            return
        }

        // Check corner resize / rotation handles on current single selection
        if let handleHit = hitTestHandles(atViewPoint: pt) {
            zoomRestoreState = nil
            if handleHit.isRotate {
                let centerView = worldToView(handleHit.item.center)
                let startAngle = atan2(Double(pt.y - centerView.y), Double(pt.x - centerView.x))
                interaction = .rotatingItem(
                    itemID: handleHit.item.id,
                    initialRotation: handleHit.item.rotationDegrees,
                    startAngleRadians: startAngle,
                    didMove: false
                )
                activeRotateHUDDegrees = handleHit.item.rotationDegrees
                needsDisplay = true
                return
            } else if let corner = handleHit.corner {
                let opposite: CornerHandle
                switch corner {
                case .topLeft: opposite = .bottomRight
                case .topRight: opposite = .bottomLeft
                case .bottomRight: opposite = .topLeft
                case .bottomLeft: opposite = .topRight
                }
                let corners = itemCornerWorldPoints(handleHit.item)
                let oppWorld = corners[opposite] ?? handleHit.item.center
                interaction = .resizingItem(
                    itemID: handleHit.item.id,
                    corner: corner,
                    initialItem: handleHit.item,
                    oppositeWorldCorner: oppWorld,
                    didMove: false
                )
                return
            }
        }

        // Hit test items
        let isAdditive = event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.command)
        if let hit = hitTestItem(atViewPoint: pt) {
            if isAdditive {
                if selectedIDs.contains(hit.id) {
                    selectedIDs.remove(hit.id)
                } else {
                    selectedIDs.insert(hit.id)
                }
            } else if !selectedIDs.contains(hit.id) {
                selectedIDs = [hit.id]
            }
            store?.selectedCanvasItemIDs = selectedIDs

            let worldStart = viewToWorld(pt)
            var initialPos: [UUID: CGPoint] = [:]
            for item in localItems where selectedIDs.contains(item.id) && !item.isLocked {
                initialPos[item.id] = item.position
            }
            interaction = .draggingItems(
                startWorldPoint: worldStart,
                initialPositions: initialPos,
                didMove: false
            )
            needsDisplay = true
        } else {
            let prevSelection = selectedIDs
            if !isAdditive {
                selectedIDs.removeAll()
                store?.selectedCanvasItemIDs = selectedIDs
            }
            interaction = .marquee(
                startViewPoint: pt,
                currentViewPoint: pt,
                initialSelection: prevSelection,
                additive: isAdditive
            )
            needsDisplay = true
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt

        if store?.isColorPickerActive == true {
            sampleColor(atViewPoint: pt)
            needsDisplay = true
            return
        }

        if quickPeekItemID != nil {
            guard isDraggingQuickPeek else { return }
            quickPeekPan.x += pt.x - lastQuickPeekDragPoint.x
            quickPeekPan.y += pt.y - lastQuickPeekDragPoint.y
            lastQuickPeekDragPoint = pt
            needsDisplay = true
            return
        }

        switch interaction {
        case .none:
            break

        case .panning(let lastPt):
            clearManualNavigationState()
            viewport.offsetX += Double(pt.x - lastPt.x)
            viewport.offsetY += Double(pt.y - lastPt.y)
            interaction = .panning(lastViewPoint: pt)
            commitViewportToStore()
            needsDisplay = true

        case .draggingItems(let startWorld, let initialPositions, _):
            zoomRestoreState = nil
            let currWorld = viewToWorld(pt)
            let dx = currWorld.x - startWorld.x
            let dy = currWorld.y - startWorld.y
            for idx in localItems.indices {
                if let orig = initialPositions[localItems[idx].id] {
                    localItems[idx].x = Double(orig.x + dx)
                    localItems[idx].y = Double(orig.y + dy)
                }
            }
            interaction = .draggingItems(
                startWorldPoint: startWorld,
                initialPositions: initialPositions,
                didMove: true
            )
            needsDisplay = true

        case .resizingItem(let itemID, let corner, let initialItem, let oppWorld, _):
            zoomRestoreState = nil
            guard let idx = localItems.firstIndex(where: { $0.id == itemID }) else { return }
            let currWorld = viewToWorld(pt)
            let rad = CGFloat(-initialItem.rotationDegrees * .pi / 180.0)
            let cosA = cos(rad)
            let sinA = sin(rad)

            let dvx = currWorld.x - oppWorld.x
            let dvy = currWorld.y - oppWorld.y
            let localDX = dvx * cosA - dvy * sinA
            let localDY = dvx * sinA + dvy * cosA

            var newW = max(abs(Double(localDX)), 28.0)
            var newH = max(abs(Double(localDY)), 28.0)

            let freeAspect = event.modifierFlags.contains(.shift)
            if !freeAspect {
                let aspect = max(initialItem.width / max(initialItem.height, 1.0), 0.05)
                if newW / newH > aspect {
                    newH = max(newW / aspect, 28.0)
                } else {
                    newW = max(newH * aspect, 28.0)
                }
            }

            let signX: CGFloat = localDX >= 0 ? 1.0 : -1.0
            let signY: CGFloat = localDY >= 0 ? 1.0 : -1.0
            let halfLocalX = signX * CGFloat(newW) * 0.5
            let halfLocalY = signY * CGFloat(newH) * 0.5

            let posRad = CGFloat(initialItem.rotationDegrees * .pi / 180.0)
            let pCos = cos(posRad)
            let pSin = sin(posRad)
            let newCenterX = oppWorld.x + halfLocalX * pCos - halfLocalY * pSin
            let newCenterY = oppWorld.y + halfLocalX * pSin + halfLocalY * pCos

            localItems[idx].width = newW
            localItems[idx].height = newH
            localItems[idx].x = Double(newCenterX) - newW * 0.5
            localItems[idx].y = Double(newCenterY) - newH * 0.5

            interaction = .resizingItem(
                itemID: itemID,
                corner: corner,
                initialItem: initialItem,
                oppositeWorldCorner: oppWorld,
                didMove: true
            )
            needsDisplay = true

        case .rotatingItem(let itemID, let initialRot, let startAngle, _):
            zoomRestoreState = nil
            guard let idx = localItems.firstIndex(where: { $0.id == itemID }) else { return }
            let centerView = worldToView(localItems[idx].center)
            let currAngle = atan2(Double(pt.y - centerView.y), Double(pt.x - centerView.x))
            let deltaDeg = (currAngle - startAngle) * 180.0 / .pi
            var nextDeg = (initialRot + deltaDeg).truncatingRemainder(dividingBy: 360.0)
            if event.modifierFlags.contains(.shift) {
                nextDeg = (nextDeg / 15.0).rounded() * 15.0
            }
            localItems[idx].rotationDegrees = nextDeg
            activeRotateHUDDegrees = nextDeg
            interaction = .rotatingItem(
                itemID: itemID,
                initialRotation: initialRot,
                startAngleRadians: startAngle,
                didMove: true
            )
            needsDisplay = true

        case .marquee(let startPt, _, let initSel, let additive):
            interaction = .marquee(
                startViewPoint: startPt,
                currentViewPoint: pt,
                initialSelection: initSel,
                additive: additive
            )
            let viewRect = CGRect(
                x: min(startPt.x, pt.x),
                y: min(startPt.y, pt.y),
                width: abs(pt.x - startPt.x),
                height: abs(pt.y - startPt.y)
            )
            let wTL = viewToWorld(viewRect.origin)
            let wBR = viewToWorld(CGPoint(x: viewRect.maxX, y: viewRect.maxY))
            let worldSelRect = CGRect(x: wTL.x, y: wTL.y, width: wBR.x - wTL.x, height: wBR.y - wTL.y)

            var hits = additive ? initSel : Set<UUID>()
            for item in localItems where transformedBoundingRect(of: item).intersects(worldSelRect) {
                hits.insert(item.id)
            }
            selectedIDs = hits
            needsDisplay = true
        }
    }

    public override func mouseUp(with event: NSEvent) {
        if isDraggingQuickPeek {
            isDraggingQuickPeek = false
            updateCursor()
            return
        }

        let finished = interaction
        interaction = .none
        activeRotateHUDDegrees = nil

        switch finished {
        case .draggingItems(_, _, let didMove) where didMove:
            let finalItems = Dictionary(uniqueKeysWithValues: localItems.map { ($0.id, $0) })
            store?.commitCanvasMutation(recordUndo: true) { doc in
                for i in doc.items.indices {
                    if let updated = finalItems[doc.items[i].id] {
                        doc.items[i].x = updated.x
                        doc.items[i].y = updated.y
                    }
                }
            }

        case .resizingItem(let itemID, _, _, _, let didMove) where didMove:
            if let updated = localItems.first(where: { $0.id == itemID }) {
                store?.commitCanvasMutation(recordUndo: true) { doc in
                    if let i = doc.items.firstIndex(where: { $0.id == itemID }) {
                        doc.items[i].x = updated.x
                        doc.items[i].y = updated.y
                        doc.items[i].width = updated.width
                        doc.items[i].height = updated.height
                    }
                }
            }

        case .rotatingItem(let itemID, _, _, let didMove) where didMove:
            if let updated = localItems.first(where: { $0.id == itemID }) {
                store?.commitCanvasMutation(recordUndo: true) { doc in
                    if let i = doc.items.firstIndex(where: { $0.id == itemID }) {
                        doc.items[i].rotationDegrees = updated.rotationDegrees
                    }
                }
            }

        case .marquee:
            store?.selectedCanvasItemIDs = selectedIDs

        default:
            break
        }

        updateCursor()
        needsDisplay = true
    }

    public override func otherMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        cancelPendingRightTapMenu()
        let pt = convert(event.locationInWindow, from: nil)
        if quickPeekItemID != nil {
            isDraggingQuickPeek = true
            lastQuickPeekDragPoint = pt
            updateCursor()
            return
        }
        clearManualNavigationState()
        interaction = .panning(lastViewPoint: pt)
        updateCursor()
    }

    public override func otherMouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if quickPeekItemID != nil {
            guard isDraggingQuickPeek else { return }
            quickPeekPan.x += pt.x - lastQuickPeekDragPoint.x
            quickPeekPan.y += pt.y - lastQuickPeekDragPoint.y
            lastQuickPeekDragPoint = pt
            needsDisplay = true
            return
        }
        guard case .panning(let lastPt) = interaction else { return }
        viewport.offsetX += Double(pt.x - lastPt.x)
        viewport.offsetY += Double(pt.y - lastPt.y)
        interaction = .panning(lastViewPoint: pt)
        commitViewportToStore()
        needsDisplay = true
    }

    public override func otherMouseUp(with event: NSEvent) {
        isDraggingQuickPeek = false
        interaction = .none
        updateCursor()
    }

    // MARK: - Right-Click & Two-Finger Double-Tap Remove (220ms Smart Zone)

    private func cancelPendingRightTapMenu() {
        pendingRightMenuTimer?.invalidate()
        pendingRightMenuTimer = nil
        pendingRightTapItemID = nil
        pendingRightTapEvent = nil
    }

    public override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard quickPeekItemID == nil else {
            store?.dismissCanvasQuickPeek()
            return
        }

        let pt = convert(event.locationInWindow, from: nil)
        let enableDoubleTapRemove = store?.settings.enableTwoFingerDoubleTapRemove ?? true

        // When setting is disabled or Control-click used: 0ms context menu everywhere
        if !enableDoubleTapRemove || event.modifierFlags.contains(.control) {
            cancelPendingRightTapMenu()
            showContextMenu(for: event)
            return
        }

        // Empty canvas -> 0ms delay, show canvas context menu immediately
        guard let hit = hitTestItem(atViewPoint: pt) else {
            cancelPendingRightTapMenu()
            showContextMenu(for: event)
            return
        }

        let now = CACurrentMediaTime()
        let isSecondTapOnSameItem = (pendingRightTapItemID == hit.id)
            && ((now - pendingRightTapTime) <= (rightTapDisambiguationWindow + 0.03) || event.clickCount >= 2)

        if isSecondTapOnSameItem {
            // 2nd right-click / two-finger tap within 220ms on the same item -> remove from canvas ONLY
            cancelPendingRightTapMenu()
            if hoveredItemID == hit.id {
                hoveredItemID = nil
                hoveredMiniAction = nil
            }
            if zoomRestoreState?.itemID == hit.id {
                zoomRestoreState = nil
            }
            store?.removeCanvasItems(ids: [hit.id])
            needsDisplay = true
            return
        }

        // 1st right-click / two-finger tap on an item -> start 220ms disambiguation timer
        cancelPendingRightTapMenu()
        pendingRightTapItemID = hit.id
        pendingRightTapTime = now
        pendingRightTapEvent = event

        let targetItemID = hit.id
        pendingRightMenuTimer = Timer.scheduledTimer(
            withTimeInterval: rightTapDisambiguationWindow,
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.pendingRightTapItemID == targetItemID,
                      let savedEvent = self.pendingRightTapEvent else { return }
                self.cancelPendingRightTapMenu()
                self.showContextMenu(for: savedEvent)
            }
        }
    }

    private func showContextMenu(for event: NSEvent) {
        guard let contextMenu = menu(for: event) else { return }
        NSMenu.popUpContextMenu(contextMenu, with: event, for: self)
    }

    // MARK: - Keyboard Handling (ShortcutManager Integrated)

    public override func keyDown(with event: NSEvent) {
        cancelPendingRightTapMenu()
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Escape: dismiss Quick Peek -> exit Eyedropper -> clear selection
        if event.keyCode == 53 {
            if quickPeekItemID != nil {
                store?.dismissCanvasQuickPeek()
            } else if store?.isColorPickerActive == true {
                store?.toggleColorPicker()
            } else {
                selectedIDs.removeAll()
                store?.selectedCanvasItemIDs = []
                needsDisplay = true
            }
            return
        }

        // Space bar: hold + drag pans canvas; quick tap toggles Quick Peek if Space is bound to canvasQuickPeek
        if event.keyCode == 49 && mods.isEmpty {
            if !event.isARepeat {
                isSpacePressed = true
                spaceDidPan = false
                spaceDownTime = CACurrentMediaTime()
                updateCursor()
            }
            return
        }

        // Check customizable shortcuts via ShortcutManager.shared
        let canvasAllowed: Set<ShortcutAction> = [
            .canvasFitScene,
            .canvasGridArrange,
            .canvasNormalizeSize,
            .canvasRemoveSelected,
            .canvasQuickPeek,
            .toggleGrayscale,
            .toggleColorPicker
        ]
        if let action = ShortcutManager.shared.matchAction(for: event, allowedActions: canvasAllowed) {
            switch action {
            case .canvasFitScene:
                if quickPeekItemID != nil {
                    quickPeekZoom = 1.0
                    quickPeekPan = .zero
                    needsDisplay = true
                } else {
                    fitSceneToViewport(animated: true)
                }
                return
            case .canvasGridArrange:
                store?.arrangeCanvasGrid()
                return
            case .canvasNormalizeSize:
                store?.normalizeSelectedCanvasItems(.area)
                return
            case .canvasRemoveSelected:
                if quickPeekItemID == nil {
                    store?.removeSelectedCanvasItems()
                }
                return
            case .canvasQuickPeek:
                store?.toggleCanvasQuickPeek()
                return
            case .toggleGrayscale:
                store?.toggleGrayscale()
                return
            case .toggleColorPicker:
                store?.toggleColorPicker()
                return
            default:
                break
            }
        }

        // Forward Delete fallback (removes selected canvas items ONLY, never touches disk)
        if event.keyCode == 117 && quickPeekItemID == nil {
            store?.removeSelectedCanvasItems()
            return
        }

        guard let chars = event.charactersIgnoringModifiers?.lowercased() else {
            super.keyDown(with: event)
            return
        }

        if mods == .command {
            switch chars {
            case "z":
                store?.undoCanvas()
                return
            case "a":
                if quickPeekItemID == nil {
                    selectedIDs = Set(localItems.map(\.id))
                    store?.selectedCanvasItemIDs = selectedIDs
                    needsDisplay = true
                }
                return
            case "0":
                if quickPeekItemID != nil {
                    quickPeekZoom = 1.0
                    quickPeekPan = .zero
                    needsDisplay = true
                } else {
                    resetZoomTo100(animated: true)
                }
                return
            case "=", "+":
                let center = CGPoint(x: bounds.midX, y: bounds.midY)
                if quickPeekItemID != nil {
                    applyQuickPeekZoom(factor: 1.25, at: center)
                } else {
                    zoomAt(viewPoint: center, factor: 1.25)
                }
                return
            case "-":
                let center = CGPoint(x: bounds.midX, y: bounds.midY)
                if quickPeekItemID != nil {
                    applyQuickPeekZoom(factor: 0.8, at: center)
                } else {
                    zoomAt(viewPoint: center, factor: 0.8)
                }
                return
            default:
                break
            }
        } else if mods == [.command, .shift] && chars == "z" {
            store?.redoCanvas()
            return
        } else if mods.isEmpty && chars == "0" {
            if quickPeekItemID != nil {
                quickPeekZoom = 1.0
                quickPeekPan = .zero
                needsDisplay = true
            } else {
                resetZoomTo100(animated: true)
            }
            return
        }

        super.keyDown(with: event)
    }

    public override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            let wasSpace = isSpacePressed
            let didPan = spaceDidPan
            let elapsed = CACurrentMediaTime() - spaceDownTime
            isSpacePressed = false
            spaceDidPan = false
            updateCursor()

            if wasSpace && !didPan && elapsed < 0.35,
               ShortcutManager.shared.combo(for: .canvasQuickPeek) == KeyCombo(key: "space") {
                store?.toggleCanvasQuickPeek()
            }
            return
        }
        super.keyUp(with: event)
    }

    // MARK: - Right-Click Context Menu (100% Localized, SF Symbols, Zero Emoji)

    public override func menu(for event: NSEvent) -> NSMenu? {
        guard quickPeekItemID == nil else { return nil }
        let pt = convert(event.locationInWindow, from: nil)
        if let hit = hitTestItem(atViewPoint: pt), !selectedIDs.contains(hit.id) {
            selectedIDs = [hit.id]
            store?.selectedCanvasItemIDs = selectedIDs
            needsDisplay = true
        }

        let l10n = L10n.shared
        let hasSelection = !selectedIDs.isEmpty
        let hasMultiple = selectedIDs.count >= 2 || (selectedIDs.isEmpty && localItems.count >= 2)
        let hasAny = !localItems.isEmpty

        let menu = NSMenu()
        menu.autoenablesItems = false

        func addItem(_ key: String, symbol: String, action: Selector, enabled: Bool) {
            let item = NSMenuItem(title: l10n.t(key), action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: l10n.t(key))
            menu.addItem(item)
        }

        addItem("canvas.menu.addFolder", symbol: "folder.badge.plus", action: #selector(menuAddFolder), enabled: true)
        menu.addItem(.separator())

        addItem("canvas.menu.arrangeGrid", symbol: "square.grid.2x2", action: #selector(menuArrangeGrid), enabled: hasAny)
        addItem("canvas.menu.packOptimal", symbol: "rectangle.grid.1x2", action: #selector(menuPackOptimal), enabled: hasAny)
        menu.addItem(.separator())

        addItem("canvas.menu.alignLeft", symbol: "align.horizontal.left", action: #selector(menuAlignLeft), enabled: hasMultiple)
        addItem("canvas.menu.alignCenter", symbol: "align.horizontal.center", action: #selector(menuAlignCenter), enabled: hasMultiple)
        addItem("canvas.menu.alignTop", symbol: "align.vertical.top", action: #selector(menuAlignTop), enabled: hasMultiple)
        menu.addItem(.separator())

        addItem("canvas.menu.normalizeWidth", symbol: "arrow.left.and.right", action: #selector(menuNormalizeWidth), enabled: hasAny)
        addItem("canvas.menu.normalizeHeight", symbol: "arrow.up.and.down", action: #selector(menuNormalizeHeight), enabled: hasAny)
        addItem("canvas.menu.normalizeSize", symbol: "aspectratio", action: #selector(menuNormalizeSize), enabled: hasAny)
        menu.addItem(.separator())

        addItem("canvas.menu.flipHorizontal", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", action: #selector(menuFlipHorizontal), enabled: hasSelection)
        addItem("canvas.menu.flipVertical", symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down", action: #selector(menuFlipVertical), enabled: hasSelection)
        addItem("canvas.menu.rotateCW", symbol: "rotate.right", action: #selector(menuRotateCW), enabled: hasSelection)
        addItem("canvas.menu.rotateCCW", symbol: "rotate.left", action: #selector(menuRotateCCW), enabled: hasSelection)
        addItem("canvas.menu.resetTransform", symbol: "arrow.counterclockwise", action: #selector(menuResetTransform), enabled: hasSelection)
        menu.addItem(.separator())

        addItem("canvas.menu.bringToFront", symbol: "square.3.layers.3d.top.filled", action: #selector(menuBringToFront), enabled: hasSelection)
        addItem("canvas.menu.revealInFinder", symbol: "folder", action: #selector(menuRevealInFinder), enabled: hasSelection)
        menu.addItem(.separator())

        addItem("canvas.menu.removeFromCanvas", symbol: "trash", action: #selector(menuRemoveFromCanvas), enabled: hasSelection)
        addItem("canvas.menu.clearCanvas", symbol: "trash.slash", action: #selector(menuClearCanvas), enabled: hasAny)

        return menu
    }

    @objc private func menuAddFolder() { store?.promptAddFolderToCanvas() }
    @objc private func menuClearCanvas() { store?.clearCanvas() }
    @objc private func menuArrangeGrid() { store?.arrangeCanvasGrid() }
    @objc private func menuPackOptimal() { store?.packCanvasOptimal() }
    @objc private func menuAlignLeft() { store?.alignSelectedCanvasItems(.left) }
    @objc private func menuAlignCenter() { store?.alignSelectedCanvasItems(.centerHorizontal) }
    @objc private func menuAlignTop() { store?.alignSelectedCanvasItems(.top) }
    @objc private func menuNormalizeWidth() { store?.normalizeSelectedCanvasItems(.width) }
    @objc private func menuNormalizeHeight() { store?.normalizeSelectedCanvasItems(.height) }
    @objc private func menuNormalizeSize() { store?.normalizeSelectedCanvasItems(.area) }
    @objc private func menuFlipHorizontal() { store?.flipSelectedCanvasItems(horizontal: true) }
    @objc private func menuFlipVertical() { store?.flipSelectedCanvasItems(horizontal: false) }
    @objc private func menuRotateCW() { store?.rotateSelectedCanvasItems(byDegrees: 90) }
    @objc private func menuRotateCCW() { store?.rotateSelectedCanvasItems(byDegrees: -90) }
    @objc private func menuResetTransform() { store?.resetSelectedCanvasItemsTransform() }
    @objc private func menuBringToFront() { store?.bringSelectedCanvasItemsToFront() }
    @objc private func menuRemoveFromCanvas() { store?.removeSelectedCanvasItems() }

    @objc private func menuRevealInFinder() {
        guard let store,
              let firstID = selectedIDs.first,
              let item = localItems.first(where: { $0.id == firstID }) else { return }
        store.revealSourceInFinder(item.source)
    }

    // MARK: - Drag & Drop from Finder (Images, Folders, ZIP/CBZ, .looop)

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard extractDroppedURLs(from: sender).isEmpty == false else { return [] }
        isDropHighlighted = true
        needsDisplay = true
        return .copy
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        return isDropHighlighted ? .copy : []
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) {
        isDropHighlighted = false
        needsDisplay = true
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropHighlighted = false
        needsDisplay = true

        let urls = extractDroppedURLs(from: sender)
        guard !urls.isEmpty, let store else { return false }

        let dropViewPt = convert(sender.draggingLocation, from: nil)
        let worldPt = viewToWorld(dropViewPt)
        store.addURLsToCanvas(urls, at: worldPt)
        return true
    }

    private func extractDroppedURLs(from info: NSDraggingInfo) -> [URL] {
        let pb = info.draggingPasteboard
        let classes: [AnyClass] = [NSURL.self]
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (pb.readObjects(forClasses: classes, options: options) as? [URL]) ?? []
    }

    // MARK: - Cursor Feedback

    private func updateCursor() {
        if store?.isColorPickerActive == true {
            NSCursor.crosshair.set()
            return
        }
        if quickPeekItemID != nil {
            if isHoveringQuickPeekClose {
                NSCursor.pointingHand.set()
            } else if isDraggingQuickPeek {
                NSCursor.closedHand.set()
            } else if quickPeekZoom > 1.02 {
                NSCursor.openHand.set()
            } else {
                NSCursor.arrow.set()
            }
            return
        }
        if case .panning = interaction {
            NSCursor.closedHand.set()
            return
        }
        if isSpacePressed {
            NSCursor.openHand.set()
            return
        }
        if hoveredMiniAction != nil {
            NSCursor.pointingHand.set()
            return
        }
        if let pt = hoverPoint, hitTestHandles(atViewPoint: pt) != nil {
            NSCursor.crosshair.set()
            return
        }
        NSCursor.arrow.set()
    }
}
