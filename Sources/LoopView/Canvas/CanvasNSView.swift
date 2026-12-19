import AppKit
import CoreGraphics
import Foundation

/// Pure AppKit infinite reference-board canvas engineered for Apple Magic Trackpad ergonomics,
/// bounded-LRU LOD-cached CoreGraphics rendering (zero CPU Gaussian blur), 180ms smooth zoom-fit/restore,
/// 220ms smart-zone two-finger double-tap removal, locked hover-to-rotate with 90-degree magnetic snap,
/// 4pt drag hysteresis, 60fps non-blocking item enter/exit/morph animations, hover mini action pills,
/// Canvas Quick Peek, multi-selection, corner resize, rotation handle, Finder & Browser drag & drop,
/// grayscale preview, live eyedropper, and zero system beeps.
@MainActor
public final class CanvasNSView: NSView {
    // MARK: - LOD Bucket & Bounded LRU Cache

    private enum ImageLOD: Int, Comparable {
        case low = 512
        case medium = 1280
        case high = 3200
        case full = 0

        static func < (lhs: ImageLOD, rhs: ImageLOD) -> Bool {
            lhs.rank < rhs.rank
        }

        private var rank: Int {
            switch self {
            case .low: return 0
            case .medium: return 1
            case .high: return 2
            case .full: return 3
            }
        }

        var maxPixelSize: Int? {
            self == .full ? nil : rawValue
        }

        static func bucket(forRenderedPixels pixels: CGFloat, zoom: Double) -> ImageLOD {
            if pixels <= 460 { return .low }
            if pixels <= 1280 { return .medium }
            if pixels <= 3200 || zoom <= 1.5 { return .high }
            return .full
        }
    }

    private struct CacheKey: Hashable {
        let sourceKey: String
        let lod: ImageLOD
        let grayscale: Bool
    }

    private struct CachedImageEntry {
        let image: CGImage
        let costBytes: Int
        var lastAccessOrder: UInt64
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

    private struct ExitingItemAnimation {
        let item: CanvasItem
        let image: CGImage?
        let startTime: CFTimeInterval
        let duration: CFTimeInterval
    }

    private struct EnteringItemAnimation {
        let startTime: CFTimeInterval
        let duration: CFTimeInterval
    }

    private struct ItemMorphAnimation {
        let fromX: Double
        let fromY: Double
        let fromWidth: Double
        let fromHeight: Double
        let fromRotation: Double
        let startTime: CFTimeInterval
        let duration: CFTimeInterval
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
            startViewPoint: CGPoint,
            startWorldPoint: CGPoint,
            initialPositions: [UUID: CGPoint],
            didMove: Bool
        )
        case resizingItem(
            itemID: UUID,
            corner: CornerHandle,
            startViewPoint: CGPoint,
            initialItem: CanvasItem,
            oppositeWorldCorner: CGPoint,
            didMove: Bool
        )
        case rotatingItem(
            itemID: UUID,
            startViewPoint: CGPoint,
            initialRotation: Double,
            startAngleRadians: Double,
            lastSnappedCardinal: Int?,
            didMove: Bool
        )
        case marquee(
            startViewPoint: CGPoint,
            currentViewPoint: CGPoint,
            initialSelection: Set<UUID>,
            additive: Bool,
            didExceedThreshold: Bool
        )
    }

    // MARK: - State

    public weak var store: AppStore?
    private var isViewActive: Bool = true

    private var localItems: [CanvasItem] = []
    private var selectedIDs: Set<UUID> = []
    private var viewport: CanvasViewportState = CanvasViewportState(offsetX: 80, offsetY: 80, zoom: 1.0)
    private var lastSyncedBoardID: UUID?
    private var lastSyncedBoardUpdatedAt: Date?
    private var lastSyncedItemCount: Int = -1
    private var lastSyncedSelectedIDs: Set<UUID> = []
    private var lastSyncedGrayscale: Bool?
    private var lastSyncedColorPicker: Bool?
    private var lastSyncedShowGrid: Bool?
    private var lastSyncedPickedColor: PickedColor?
    private var lastSyncedAppearance: AppAppearance?
    private var lastSyncedAnimationsEnabled: Bool?
    private var hasSyncedOnce: Bool = false
    private var lastFitSceneTrigger: Int = 0
    private var lastResetZoomTrigger: Int = 0

    // Viewport commit throttling, debounce & interactive Fast-LOD settle timer
    private var isSyncingViewportToStore: Bool = false
    private var hasDeferredViewportCommit: Bool = false
    private var viewportCommitGeneration: UInt64 = 0
    private var viewportIdleCommitTimer: Timer?
    private var isInteractivelyNavigating: Bool = false
    private var interactiveSettleTimer: Timer?
    private var lastZoomPercentBadgeSyncTime: CFTimeInterval = 0
    private var pendingFitScene: Bool = false

    // Smooth camera animation & double-click zoom-fit <-> restore
    private var zoomRestoreState: ZoomRestoreState?
    private var viewportAnimation: ViewportAnimation?
    private var animationTimer: Timer?

    // Non-blocking 60fps Canvas item animations (gated by animationsEnabled)
    private var exitingItems: [ExitingItemAnimation] = []
    private var enteringAnimations: [UUID: EnteringItemAnimation] = [:]
    private var itemMorphs: [UUID: ItemMorphAnimation] = [:]

    // Two-finger double-tap remove (220ms smart zone disambiguation + 140ms post-remove cooldown)
    private var pendingRightTapItemID: UUID?
    private var pendingRightTapTime: CFTimeInterval = 0
    private var pendingRightTapEvent: NSEvent?
    private var pendingRightMenuTimer: Timer?
    private var lastRightRemoveTime: CFTimeInterval = 0

    // Two-finger trackpad rotate state (locked per gesture, hover-to-rotate + 90-deg magnetic snap)
    private var hasLockedRotateGesture: Bool = false
    private var isRotatingWithTrackpad: Bool = false
    private var rotateTargetIDs: Set<UUID> = []
    private var rawRotateAccumDegrees: [UUID: Double] = [:]
    private var lastRotateSnappedCardinal: Int?
    private var activeRotateHUDDegrees: Double?
    private var activeRotateHUDIsSnapped: Bool = false

    // Hover mini action pill state (zero background timer redraws)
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

    // Bounded LRU image cache + 30s negative failure cache
    private var imageCache: [CacheKey: CachedImageEntry] = [:]
    private var cacheTotalCostBytes: Int = 0
    private var cacheAccessCounter: UInt64 = 0
    private var inFlightLoads: Set<CacheKey> = []
    private var failedLoads: [CacheKey: CFTimeInterval] = [:]
    private var trackingAreaRef: NSTrackingArea?
    private var languageObserver: NSObjectProtocol?

    private let minZoom: Double = 0.05
    private let maxZoom: Double = 32.0
    private let maxCacheEntries: Int = 72
    private let maxCacheCostBytes: Int = 180 * 1024 * 1024
    private let failedLoadBackoffSeconds: CFTimeInterval = 30.0
    private let handleVisualRadius: CGFloat = 5.0
    private let handleHitRadius: CGFloat = 11.0
    private let rotateHandleOffset: CGFloat = 26.0
    private let dragHysteresisPt: CGFloat = 4.0
    private let zoomAnimationDuration: CFTimeInterval = 0.18
    private let itemExitDuration: CFTimeInterval = 0.22
    private let itemEnterDuration: CFTimeInterval = 0.20
    private let itemMorphDuration: CFTimeInterval = 0.22
    private let rightTapDisambiguationWindow: CFTimeInterval = 0.22
    private let postRightRemoveCooldown: CFTimeInterval = 0.14
    private static let mediaIDsPasteboardPrefix = "loopview-media-ids:"

    private var isAnimationEnabled: Bool {
        store?.animationsEnabled ?? true
    }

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
        registerForDraggedTypes([.fileURL, .string])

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
        viewportIdleCommitTimer?.invalidate()
        interactiveSettleTimer?.invalidate()
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
    }

    // MARK: - Active / Sleep Lifecycle

    public func setActiveMode(_ active: Bool) {
        if !active {
            let wasActive = isViewActive
            isViewActive = false
            isHidden = true
            animationTimer?.invalidate()
            animationTimer = nil
            viewportIdleCommitTimer?.invalidate()
            viewportIdleCommitTimer = nil
            interactiveSettleTimer?.invalidate()
            interactiveSettleTimer = nil
            isInteractivelyNavigating = false
            cancelPendingRightTapMenu()
            resetTrackpadRotateState()
            hoveredItemID = nil
            hoveredMiniAction = nil
            hoverPoint = nil
            isSpacePressed = false
            if let existing = trackingAreaRef {
                removeTrackingArea(existing)
                trackingAreaRef = nil
            }
            if wasActive {
                NSCursor.arrow.set()
            }
            return
        }

        let wasInactive = !isViewActive
        isViewActive = true
        isHidden = false
        if wasInactive {
            updateTrackingAreas()
            needsDisplay = true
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
            trackingAreaRef = nil
        }
        guard isViewActive else { return }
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
        if window != nil && isViewActive {
            window?.acceptsMouseMovedEvents = true
        } else {
            animationTimer?.invalidate()
            animationTimer = nil
            viewportIdleCommitTimer?.invalidate()
            viewportIdleCommitTimer = nil
            interactiveSettleTimer?.invalidate()
            interactiveSettleTimer = nil
            isInteractivelyNavigating = false
            if window == nil {
                clearImageCache()
            }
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

    // MARK: - Sync from AppStore (Strict Dirty Check)

    public func syncFromStore(_ store: AppStore) {
        self.store = store
        let now = CACurrentMediaTime()
        let animationsOn = store.animationsEnabled
        var dirty = false

        if lastSyncedAnimationsEnabled != animationsOn {
            lastSyncedAnimationsEnabled = animationsOn
            if !animationsOn {
                flushAllAnimationsImmediately()
                dirty = true
            }
        }

        let boardChanged = (lastSyncedBoardID != store.board.id)
        if boardChanged {
            lastSyncedBoardID = store.board.id
            cancelViewportAnimation()
            cancelPendingRightTapMenu()
            viewportIdleCommitTimer?.invalidate()
            viewportIdleCommitTimer = nil
            clearItemAnimations()
            resetTrackpadRotateState()
            zoomRestoreState = nil
            hoveredItemID = nil
            hoveredMiniAction = nil
            failedLoads.removeAll()
            viewport = store.board.viewport
            if imageCache.count > maxCacheEntries / 2 {
                clearImageCache()
            }
            dirty = true
        }

        let itemsChanged = boardChanged
            || lastSyncedBoardUpdatedAt != store.board.updatedAt
            || lastSyncedItemCount != store.board.items.count
        let selectionChanged = lastSyncedSelectedIDs != store.selectedCanvasItemIDs

        if !isActiveItemTransform && (itemsChanged || selectionChanged) {
            if itemsChanged {
                let previousItems = localItems
                let newItems = store.board.items
                if !boardChanged && hasSyncedOnce && animationsOn {
                    scheduleItemDiffAnimations(from: previousItems, to: newItems, now: now, grayscale: store.isGrayscalePreview)
                }
                localItems = newItems
                lastSyncedBoardUpdatedAt = store.board.updatedAt
                lastSyncedItemCount = newItems.count
            }

            selectedIDs = store.selectedCanvasItemIDs
            lastSyncedSelectedIDs = selectedIDs
            let validIDs = Set(localItems.map(\.id))

            if let hid = hoveredItemID, !validIDs.contains(hid) {
                hoveredItemID = nil
                hoveredMiniAction = nil
            }
            if let restored = zoomRestoreState, !validIDs.contains(restored.itemID) {
                zoomRestoreState = nil
            }
            if !rotateTargetIDs.isEmpty {
                rotateTargetIDs = rotateTargetIDs.intersection(validIDs)
                if rotateTargetIDs.isEmpty {
                    resetTrackpadRotateState()
                }
            }
            dirty = true
        }
        hasSyncedOnce = true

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
                if animationsOn {
                    quickPeekOpacity = 0.0
                    quickPeekFadeStartTime = now
                    ensureAnimationTimerRunning()
                } else {
                    quickPeekOpacity = 1.0
                    quickPeekFadeStartTime = nil
                }
                if let peekItem = localItems.first(where: { $0.id == peekID }) {
                    requestImageLoad(item: peekItem, lod: .high, grayscale: store.isGrayscalePreview)
                }
            } else {
                quickPeekOpacity = 0.0
                quickPeekFadeStartTime = nil
            }
            dirty = true
        }

        if lastSyncedGrayscale != store.isGrayscalePreview {
            lastSyncedGrayscale = store.isGrayscalePreview
            dirty = true
        }
        if lastSyncedColorPicker != store.isColorPickerActive {
            lastSyncedColorPicker = store.isColorPickerActive
            dirty = true
        }
        if lastSyncedShowGrid != store.settings.showCanvasGrid {
            lastSyncedShowGrid = store.settings.showCanvasGrid
            dirty = true
        }
        if store.isColorPickerActive && lastSyncedPickedColor != store.pickedColor {
            lastSyncedPickedColor = store.pickedColor
            dirty = true
        }
        if lastSyncedAppearance != store.settings.appearance {
            lastSyncedAppearance = store.settings.appearance
            dirty = true
        }

        var didApplyViewportTrigger = false

        if store.canvasFitSceneTrigger != lastFitSceneTrigger {
            lastFitSceneTrigger = store.canvasFitSceneTrigger
            didApplyViewportTrigger = true
            fitSceneToViewport(
                deferStoreSync: true,
                animated: animationsOn && bounds.width > 20 && bounds.height > 20
            )
            dirty = true
        }

        if store.canvasResetZoomTrigger != lastResetZoomTrigger {
            lastResetZoomTrigger = store.canvasResetZoomTrigger
            didApplyViewportTrigger = true
            resetZoomTo100(deferStoreSync: true, animated: animationsOn)
            dirty = true
        }

        if !isSyncingViewportToStore && !boardChanged && !didApplyViewportTrigger
            && !pendingFitScene && !hasDeferredViewportCommit
            && viewportAnimation == nil && viewportIdleCommitTimer == nil {
            let dv = abs(store.board.viewport.zoom - viewport.zoom)
            let dx = abs(store.board.viewport.offsetX - viewport.offsetX)
            let dy = abs(store.board.viewport.offsetY - viewport.offsetY)
            if dv > 0.001 || dx > 2.0 || dy > 2.0 {
                viewport = store.board.viewport
                dirty = true
            }
        }

        if dirty {
            updateCursor()
            needsDisplay = true
        }
    }

    private func scheduleItemDiffAnimations(
        from previousItems: [CanvasItem],
        to newItems: [CanvasItem],
        now: CFTimeInterval,
        grayscale: Bool
    ) {
        let prevByID = Dictionary(uniqueKeysWithValues: previousItems.map { ($0.id, $0) })
        let newIDs = Set(newItems.map(\.id))
        var triggeredAny = false

        // 1. Deleted / Cleared items -> 220ms non-blocking exit animation
        let removedItems = previousItems.filter { !newIDs.contains($0.id) }
        if !removedItems.isEmpty {
            let maxAnimatedExits = 40
            for oldItem in removedItems.prefix(maxAnimatedExits) {
                let visualItem = displayedItem(for: oldItem, now: now)
                let cached = bestCachedImage(for: oldItem.source.canonicalKey, grayscale: grayscale)
                exitingItems.append(
                    ExitingItemAnimation(
                        item: visualItem,
                        image: cached,
                        startTime: now,
                        duration: itemExitDuration
                    )
                )
                enteringAnimations.removeValue(forKey: oldItem.id)
                itemMorphs.removeValue(forKey: oldItem.id)
            }
            if exitingItems.count > maxAnimatedExits {
                exitingItems.removeFirst(exitingItems.count - maxAnimatedExits)
            }
            triggeredAny = true
        }

        // 2. Newly added or Undo-restored items -> 200ms back-spring enter animation
        for newItem in newItems where prevByID[newItem.id] == nil {
            exitingItems.removeAll { $0.item.id == newItem.id }
            enteringAnimations[newItem.id] = EnteringItemAnimation(
                startTime: now,
                duration: itemEnterDuration
            )
            triggeredAny = true
        }

        // 3. Surviving items whose geometry changed -> 220ms cubic ease-out layout morph
        for newItem in newItems {
            guard let oldItem = prevByID[newItem.id] else { continue }
            let cur = displayedItem(for: oldItem, now: now)
            let rotDiff = abs(CanvasDrawingHelpers.shortestAngleDelta(from: cur.rotationDegrees, to: newItem.rotationDegrees))
            let moved = abs(cur.x - newItem.x) > 0.5
                || abs(cur.y - newItem.y) > 0.5
                || abs(cur.width - newItem.width) > 0.5
                || abs(cur.height - newItem.height) > 0.5
                || rotDiff > 0.25
            if moved {
                itemMorphs[newItem.id] = ItemMorphAnimation(
                    fromX: cur.x,
                    fromY: cur.y,
                    fromWidth: cur.width,
                    fromHeight: cur.height,
                    fromRotation: cur.rotationDegrees,
                    startTime: now,
                    duration: itemMorphDuration
                )
                triggeredAny = true
            }
        }

        if triggeredAny {
            ensureAnimationTimerRunning()
        }
    }

    private var isActiveItemTransform: Bool {
        switch interaction {
        case .draggingItems(_, _, _, let didMove):
            return didMove
        case .resizingItem(_, _, _, _, _, let didMove):
            return didMove
        case .rotatingItem(_, _, _, _, _, let didMove):
            return didMove
        case .none, .panning, .marquee:
            return isRotatingWithTrackpad
        }
    }

    private func resetTrackpadRotateState() {
        hasLockedRotateGesture = false
        isRotatingWithTrackpad = false
        rotateTargetIDs.removeAll()
        rawRotateAccumDegrees.removeAll()
        lastRotateSnappedCardinal = nil
        activeRotateHUDDegrees = nil
        activeRotateHUDIsSnapped = false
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

    /// Commits `viewport` to `AppStore` once (called on gesture end, animation finish, or idle debounce).
    private func commitViewportToStore(deferToNextRunLoop: Bool = false) {
        viewportIdleCommitTimer?.invalidate()
        viewportIdleCommitTimer = nil
        guard let store else { return }
        viewportCommitGeneration &+= 1
        let gen = viewportCommitGeneration

        if deferToNextRunLoop {
            hasDeferredViewportCommit = true
            let snapshot = viewport
            DispatchQueue.main.async { [weak self, weak store] in
                guard let self, let store else { return }
                guard gen == self.viewportCommitGeneration else { return }
                self.hasDeferredViewportCommit = false
                self.isSyncingViewportToStore = true
                store.updateCanvasViewport(snapshot)
                self.isSyncingViewportToStore = false
            }
            return
        }

        hasDeferredViewportCommit = false
        isSyncingViewportToStore = true
        store.updateCanvasViewport(viewport)
        isSyncingViewportToStore = false
    }

    /// Keeps `viewport` strictly local during continuous trackpad/mouse gestures, updating the decoupled
    /// `LiveHUDState.canvasZoomPercent` badge at <= 10 Hz and committing `board.viewport` once after 140ms idle.
    private func scheduleInteractiveViewportCommit() {
        viewportCommitGeneration &+= 1
        let now = CACurrentMediaTime()
        if let store, (now - lastZoomPercentBadgeSyncTime) >= 0.10 {
            let pct = max(Int((viewport.zoom * 100.0).rounded()), 1)
            if store.hudState.canvasZoomPercent != pct {
                lastZoomPercentBadgeSyncTime = now
                isSyncingViewportToStore = true
                store.hudState.canvasZoomPercent = pct
                isSyncingViewportToStore = false
            }
        }

        viewportIdleCommitTimer?.invalidate()
        viewportIdleCommitTimer = Timer.scheduledTimer(withTimeInterval: 0.14, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.commitViewportToStore(deferToNextRunLoop: false)
            }
        }
    }

    /// Marks the canvas as interactively panning/zooming/dragging so heavy `.high`/`.full` decodes pause
    /// and cached lower LODs render with fast `.low` interpolation; settles & sharpens 80ms after idle.
    private func beginInteractiveNavigation() {
        isInteractivelyNavigating = true
        interactiveSettleTimer?.invalidate()
        interactiveSettleTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.interactiveSettleTimer = nil
                if self.isInteractivelyNavigating {
                    self.isInteractivelyNavigating = false
                    if self.isViewActive {
                        self.needsDisplay = true
                    }
                }
            }
        }
    }

    // MARK: - Unified 60fps Animation Engine (Gated by animationsEnabled, Zero Idle CPU)

    private func hasActiveAnimations() -> Bool {
        viewportAnimation != nil
            || quickPeekFadeStartTime != nil
            || !exitingItems.isEmpty
            || !enteringAnimations.isEmpty
            || !itemMorphs.isEmpty
    }

    private func ensureAnimationTimerRunning() {
        guard animationTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stepAnimations()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    private func stopAnimationTimerIfIdle() {
        if !hasActiveAnimations() {
            animationTimer?.invalidate()
            animationTimer = nil
        }
    }

    private func cancelViewportAnimation() {
        viewportAnimation = nil
        stopAnimationTimerIfIdle()
    }

    private func clearItemAnimations() {
        exitingItems.removeAll()
        enteringAnimations.removeAll()
        itemMorphs.removeAll()
        stopAnimationTimerIfIdle()
    }

    private func flushAllAnimationsImmediately() {
        if let anim = viewportAnimation {
            viewport = anim.targetViewport
            viewportAnimation = nil
            commitViewportToStore(deferToNextRunLoop: anim.deferStoreSync)
        }
        exitingItems.removeAll()
        enteringAnimations.removeAll()
        itemMorphs.removeAll()
        if quickPeekFadeStartTime != nil {
            quickPeekFadeStartTime = nil
            quickPeekOpacity = quickPeekItemID != nil ? 1.0 : 0.0
        }
        stopAnimationTimerIfIdle()
    }

    private func animateViewport(
        to target: CanvasViewportState,
        duration: CFTimeInterval = 0.18,
        deferStoreSync: Bool = false
    ) {
        viewportCommitGeneration &+= 1
        viewportIdleCommitTimer?.invalidate()
        viewportIdleCommitTimer = nil
        let effectiveDuration = isAnimationEnabled ? duration : 0.0
        guard effectiveDuration > 0.001, bounds.width > 20, bounds.height > 20 else {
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
            duration: effectiveDuration,
            deferStoreSync: deferStoreSync
        )
        ensureAnimationTimerRunning()
    }

    private func displayedItem(for item: CanvasItem, now: CFTimeInterval) -> CanvasItem {
        guard let morph = itemMorphs[item.id] else { return item }
        let rawT = (now - morph.startTime) / max(morph.duration, 0.001)
        if rawT >= 1.0 { return item }
        let t = min(max(rawT, 0.0), 1.0)
        let u = 1.0 - pow(1.0 - t, 3.0)

        var out = item
        out.x = morph.fromX + (item.x - morph.fromX) * u
        out.y = morph.fromY + (item.y - morph.fromY) * u
        out.width = morph.fromWidth + (item.width - morph.fromWidth) * u
        out.height = morph.fromHeight + (item.height - morph.fromHeight) * u
        let rotDelta = CanvasDrawingHelpers.shortestAngleDelta(from: morph.fromRotation, to: item.rotationDegrees)
        out.rotationDegrees = morph.fromRotation + rotDelta * u
        return out
    }

    private func enterTransform(for itemID: UUID, now: CFTimeInterval) -> (scale: CGFloat, alpha: CGFloat) {
        guard let enter = enteringAnimations[itemID] else { return (1.0, 1.0) }
        let rawT = (now - enter.startTime) / max(enter.duration, 0.001)
        if rawT >= 1.0 { return (1.0, 1.0) }
        let t = min(max(rawT, 0.0), 1.0)
        let c1 = 1.35
        let c3 = c1 + 1.0
        let back = 1.0 + c3 * pow(t - 1.0, 3.0) + c1 * pow(t - 1.0, 2.0)
        let scale = CGFloat(0.86 + 0.14 * back)
        let alpha = CGFloat(min(t * 1.45, 1.0))
        return (scale, alpha)
    }

    private func setHoveredItem(_ itemID: UUID?, action: HoverMiniAction?) {
        guard hoveredItemID != itemID || hoveredMiniAction != action else { return }
        hoveredItemID = itemID
        hoveredMiniAction = action
        needsDisplay = true
    }

    private func stepAnimations() {
        let now = CACurrentMediaTime()
        var needsRedraw = false

        if let anim = viewportAnimation {
            viewportCommitGeneration &+= 1
            let rawT = (now - anim.startTime) / max(anim.duration, 0.001)
            if rawT >= 1.0 {
                viewport = anim.targetViewport
                viewportAnimation = nil
                commitViewportToStore(deferToNextRunLoop: anim.deferStoreSync)
                needsRedraw = true
            } else {
                let clampedT = min(max(rawT, 0.0), 1.0)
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

        if !exitingItems.isEmpty {
            exitingItems.removeAll { (now - $0.startTime) >= $0.duration }
            needsRedraw = true
        }

        if !enteringAnimations.isEmpty {
            for (id, enter) in enteringAnimations where (now - enter.startTime) >= enter.duration {
                enteringAnimations.removeValue(forKey: id)
            }
            needsRedraw = true
        }

        if !itemMorphs.isEmpty {
            for (id, morph) in itemMorphs where (now - morph.startTime) >= morph.duration {
                itemMorphs.removeValue(forKey: id)
            }
            needsRedraw = true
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
        viewportCommitGeneration &+= 1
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

        scheduleInteractiveViewportCommit()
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
            duration: (animated && isAnimationEnabled) ? zoomAnimationDuration : 0,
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
            duration: (animated && isAnimationEnabled) ? zoomAnimationDuration : 0,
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
              !isRotatingWithTrackpad,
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

    // MARK: - Bounded LRU LOD Cache & Negative Load Cache

    private func cachedImage(for key: CacheKey) -> CGImage? {
        guard var entry = imageCache[key] else { return nil }
        cacheAccessCounter &+= 1
        entry.lastAccessOrder = cacheAccessCounter
        imageCache[key] = entry
        return entry.image
    }

    private func storeCachedImage(_ image: CGImage, for key: CacheKey) {
        let cost = max(image.width * image.height * 4, 4096)
        if let existing = imageCache[key] {
            cacheTotalCostBytes -= existing.costBytes
        }
        cacheAccessCounter &+= 1
        imageCache[key] = CachedImageEntry(image: image, costBytes: cost, lastAccessOrder: cacheAccessCounter)
        cacheTotalCostBytes += cost
        evictCacheIfNeeded()
    }

    private func evictCacheIfNeeded() {
        while imageCache.count > maxCacheEntries || cacheTotalCostBytes > maxCacheCostBytes {
            guard let oldestKey = imageCache.min(by: { $0.value.lastAccessOrder < $1.value.lastAccessOrder })?.key else {
                break
            }
            if let removed = imageCache.removeValue(forKey: oldestKey) {
                cacheTotalCostBytes = max(cacheTotalCostBytes - removed.costBytes, 0)
            }
        }
    }

    private func clearImageCache() {
        imageCache.removeAll(keepingCapacity: false)
        cacheTotalCostBytes = 0
    }

    private func bestCachedImage(for sourceKey: String, grayscale: Bool) -> CGImage? {
        if grayscale {
            for lod in [ImageLOD.high, ImageLOD.medium, ImageLOD.full, ImageLOD.low] {
                if let img = cachedImage(for: CacheKey(sourceKey: sourceKey, lod: lod, grayscale: true)) {
                    return img
                }
            }
        }
        for lod in [ImageLOD.high, ImageLOD.medium, ImageLOD.full, ImageLOD.low] {
            if let img = cachedImage(for: CacheKey(sourceKey: sourceKey, lod: lod, grayscale: false)) {
                return img
            }
        }
        return nil
    }

    private func imageForDrawing(item: CanvasItem, renderedPixels: CGFloat, grayscale: Bool) -> CGImage? {
        let sourceKey = item.source.canonicalKey

        // Interactive Fast-LOD Pipeline: during active pan/zoom/drag, return any cached LOD immediately
        // without kicking off heavy `.high`/`.full` decodes; settle timer sharpens 80ms after gesture stops.
        if isInteractivelyNavigating {
            for fastLOD in [ImageLOD.medium, ImageLOD.low, ImageLOD.high, ImageLOD.full] {
                if let hit = cachedImage(for: CacheKey(sourceKey: sourceKey, lod: fastLOD, grayscale: grayscale)) {
                    return hit
                }
            }
            if grayscale {
                for fastLOD in [ImageLOD.medium, ImageLOD.low, ImageLOD.high, ImageLOD.full] {
                    if let hit = cachedImage(for: CacheKey(sourceKey: sourceKey, lod: fastLOD, grayscale: false)) {
                        return hit
                    }
                }
            }
            // Newly revealed item mid-pan: request only lightweight 512px `.low` LOD
            requestImageLoad(item: item, lod: .low, grayscale: grayscale)
            return nil
        }

        let desiredLOD = ImageLOD.bucket(forRenderedPixels: renderedPixels, zoom: viewport.zoom)
        let targetKey = CacheKey(sourceKey: sourceKey, lod: desiredLOD, grayscale: grayscale)
        if let hit = cachedImage(for: targetKey) {
            return hit
        }

        requestImageLoad(item: item, lod: desiredLOD, grayscale: grayscale)

        for fallbackLOD in [ImageLOD.high, ImageLOD.medium, ImageLOD.full, ImageLOD.low] where fallbackLOD != desiredLOD {
            let key = CacheKey(sourceKey: sourceKey, lod: fallbackLOD, grayscale: grayscale)
            if let hit = cachedImage(for: key) {
                return hit
            }
        }
        if grayscale {
            for fallbackLOD in [desiredLOD, ImageLOD.high, ImageLOD.medium, ImageLOD.full, ImageLOD.low] {
                let key = CacheKey(sourceKey: sourceKey, lod: fallbackLOD, grayscale: false)
                if let hit = cachedImage(for: key) {
                    return hit
                }
            }
        }
        return nil
    }

    private func requestImageLoad(item: CanvasItem, lod: ImageLOD, grayscale: Bool) {
        let key = CacheKey(sourceKey: item.source.canonicalKey, lod: lod, grayscale: grayscale)
        guard !inFlightLoads.contains(key) else { return }

        // Negative load cache: skip retrying recently failed/missing files for 30s
        let now = CACurrentMediaTime()
        if let failedAt = failedLoads[key], (now - failedAt) < failedLoadBackoffSeconds {
            return
        }

        inFlightLoads.insert(key)

        let loader = store?.imageLoader ?? ImageLoaderService.shared
        let itemSnapshot = item

        Task { [weak self] in
            guard let colorCG = await loader.loadCGImage(for: itemSnapshot, maxPixelSize: lod.maxPixelSize) else {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.inFlightLoads.remove(key)
                    self.failedLoads[key] = CACurrentMediaTime()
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
                self.failedLoads.removeValue(forKey: key)
                guard self.window != nil else { return }
                let colorKey = CacheKey(sourceKey: itemSnapshot.source.canonicalKey, lod: lod, grayscale: false)
                self.storeCachedImage(colorCG, for: colorKey)
                if grayscale {
                    self.storeCachedImage(finalCG, for: key)
                }
                self.needsDisplay = true
            }
        }
    }

    // MARK: - Eyedropper Sampling

    private func sampleColor(atViewPoint viewPoint: CGPoint) {
        guard let store, store.isColorPickerActive else { return }

        if let peekItem = activeQuickPeekItem() {
            guard let cg = bestCachedImage(for: peekItem.source.canonicalKey, grayscale: false) else { return }
            let drawRect = quickPeekImageDrawRect(for: peekItem, image: cg)
            guard drawRect.contains(viewPoint), drawRect.width > 0, drawRect.height > 0 else { return }
            var u = (viewPoint.x - drawRect.minX) / drawRect.width
            var v = (viewPoint.y - drawRect.minY) / drawRect.height
            if peekItem.flipHorizontal { u = 1.0 - u }
            if peekItem.flipVertical { v = 1.0 - v }
            if let picked = store.imageLoader.sampleColor(in: cg, atNormalizedPoint: CGPoint(x: u, y: v)),
               picked != store.pickedColor {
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
        if let cg = bestCachedImage(for: item.source.canonicalKey, grayscale: false),
           let picked = store.imageLoader.sampleColor(in: cg, atNormalizedPoint: normPt),
           picked != store.pickedColor {
            store.setPickedColor(picked)
        }
    }

    // MARK: - Drawing (Zero CPU Gaussian Blur)

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: bounds)

        let now = CACurrentMediaTime()
        let isDark = CanvasDrawingHelpers.isDarkAppearance(for: self)

        CanvasDrawingHelpers.studioBackgroundColor(isDark: isDark).setFill()
        bounds.fill()

        if store?.settings.showCanvasGrid ?? true {
            drawAdaptiveGrid(in: ctx, isDark: isDark)
        }

        let grayscale = store?.isGrayscalePreview ?? false
        if localItems.isEmpty && exitingItems.isEmpty {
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
                let visualItem = displayedItem(for: item, now: now)
                let itemBounds = transformedBoundingRect(of: visualItem)
                guard itemBounds.intersects(visWorld) else { continue }
                let (enterScale, enterAlpha) = enterTransform(for: item.id, now: now)
                drawCanvasItem(
                    visualItem,
                    in: ctx,
                    backingScale: backingScale,
                    grayscale: grayscale,
                    isDark: isDark,
                    extraScale: enterScale,
                    extraAlpha: enterAlpha,
                    extraOffsetY: 0
                )
            }

            for exitAnim in exitingItems {
                let rawT = (now - exitAnim.startTime) / max(exitAnim.duration, 0.001)
                guard rawT < 1.0 else { continue }
                let t = min(max(rawT, 0.0), 1.0)
                let u = CGFloat(1.0 - pow(1.0 - t, 3.0))
                let scale: CGFloat = 1.0 - 0.28 * u
                let alpha: CGFloat = max(1.0 - u, 0.0)
                let driftY: CGFloat = -16.0 * u
                drawExitingCanvasItem(
                    exitAnim.item,
                    cachedImage: exitAnim.image,
                    in: ctx,
                    isDark: isDark,
                    scale: scale,
                    alpha: alpha,
                    driftY: driftY
                )
            }

            if !localItems.isEmpty {
                drawSelectionChrome(in: ctx, isDark: isDark, now: now)
            }

            if quickPeekItemID == nil,
               store?.isColorPickerActive != true,
               case .none = interaction,
               !isSpacePressed,
               !isRotatingWithTrackpad,
               let hid = hoveredItemID,
               let hoveredItem = localItems.first(where: { $0.id == hid }) {
                let visualHovered = displayedItem(for: hoveredItem, now: now)
                drawHoverMiniActionPill(for: visualHovered, in: ctx)
            }
        }

        if case .marquee(let startPt, let currPt, _, _, let didExceed) = interaction, didExceed {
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

        if let deg = activeRotateHUDDegrees {
            let text = CanvasDrawingHelpers.formatRotationBadge(deg, isSnapped: activeRotateHUDIsSnapped)
            let accent = activeRotateHUDIsSnapped
                ? NSColor(calibratedRed: 0.25, green: 0.85, blue: 0.98, alpha: 1.0)
                : NSColor.controlAccentColor
            let anchor = hoverPoint ?? CGPoint(x: bounds.midX, y: 44)
            let badgeX = min(max(anchor.x + 16, 14), bounds.maxX - 88)
            let badgeY = min(max(anchor.y - 30, 14), bounds.maxY - 36)
            CanvasDrawingHelpers.drawStudioBadge(
                text: text,
                at: CGPoint(x: badgeX, y: badgeY),
                accentColor: accent,
                isDark: isDark
            )
        }

        if let peekItem = activeQuickPeekItem() {
            drawQuickPeekOverlay(for: peekItem, in: ctx, grayscale: grayscale)
        }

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
        isDark: Bool,
        extraScale: CGFloat,
        extraAlpha: CGFloat,
        extraOffsetY: CGFloat
    ) {
        let z = CGFloat(viewport.zoom)
        let viewW = CGFloat(item.width) * z * extraScale
        let viewH = CGFloat(item.height) * z * extraScale
        let centerView = worldToView(item.center)
        let adjCenterY = centerView.y + extraOffsetY
        let viewRect = CGRect(
            x: centerView.x - viewW * 0.5,
            y: adjCenterY - viewH * 0.5,
            width: viewW,
            height: viewH
        )
        let effectiveAlpha = Double(extraAlpha) * item.opacity

        // Zero-blur GPU-friendly studio framing (replaces costly CPU Gaussian shadow blur)
        CanvasDrawingHelpers.drawStudioFrameBackdrop(
            in: viewRect,
            context: ctx,
            isDark: isDark,
            rotationDegrees: item.rotationDegrees,
            alpha: CGFloat(effectiveAlpha)
        )

        let maxRenderedPx = max(viewW, viewH) * backingScale
        if let cgImage = imageForDrawing(item: item, renderedPixels: maxRenderedPx, grayscale: grayscale) {
            let quality: CGInterpolationQuality
            if isInteractivelyNavigating {
                quality = .low
            } else {
                quality = z >= 3.0 ? .none : .medium
            }
            CanvasDrawingHelpers.drawFlippedCGImage(
                cgImage,
                in: viewRect,
                context: ctx,
                rotationDegrees: item.rotationDegrees,
                flipHorizontal: item.flipHorizontal,
                flipVertical: item.flipVertical,
                opacity: effectiveAlpha,
                interpolation: quality
            )
        }
    }

    private func drawExitingCanvasItem(
        _ item: CanvasItem,
        cachedImage: CGImage?,
        in ctx: CGContext,
        isDark: Bool,
        scale: CGFloat,
        alpha: CGFloat,
        driftY: CGFloat
    ) {
        guard alpha > 0.01 else { return }
        let z = CGFloat(viewport.zoom)
        let viewW = CGFloat(item.width) * z * scale
        let viewH = CGFloat(item.height) * z * scale
        let centerView = worldToView(item.center)
        let adjCenterY = centerView.y + driftY
        let viewRect = CGRect(
            x: centerView.x - viewW * 0.5,
            y: adjCenterY - viewH * 0.5,
            width: viewW,
            height: viewH
        )
        let effectiveAlpha = Double(alpha) * item.opacity

        if let cg = cachedImage {
            CanvasDrawingHelpers.drawFlippedCGImage(
                cg,
                in: viewRect,
                context: ctx,
                rotationDegrees: item.rotationDegrees,
                flipHorizontal: item.flipHorizontal,
                flipVertical: item.flipVertical,
                opacity: effectiveAlpha,
                interpolation: .low
            )
        } else {
            CanvasDrawingHelpers.drawStudioFrameBackdrop(
                in: viewRect,
                context: ctx,
                isDark: isDark,
                rotationDegrees: item.rotationDegrees,
                alpha: CGFloat(effectiveAlpha)
            )
        }
    }

    private func drawSelectionChrome(in ctx: CGContext, isDark: Bool, now: CFTimeInterval) {
        let selectedItems = localItems.filter { selectedIDs.contains($0.id) }
        guard !selectedItems.isEmpty else { return }

        let accent = NSColor.controlAccentColor
        let z = CGFloat(viewport.zoom)

        for rawItem in selectedItems {
            let item = displayedItem(for: rawItem, now: now)
            let (enterScale, enterAlpha) = enterTransform(for: rawItem.id, now: now)
            let viewW = CGFloat(item.width) * z * enterScale
            let viewH = CGFloat(item.height) * z * enterScale
            let centerView = worldToView(item.center)

            ctx.saveGState()
            ctx.setAlpha(enterAlpha)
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

        if selectedItems.count == 1, let rawSingle = selectedItems.first, !rawSingle.isLocked {
            let single = displayedItem(for: rawSingle, now: now)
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

        // Crisp zero-blur translucent capsule with soft outer rim
        let rimRect = geo.pillRect.insetBy(dx: -1.0, dy: -1.0).offsetBy(dx: 0, dy: 1.0)
        NSColor.black.withAlphaComponent(0.32).setFill()
        NSBezierPath(roundedRect: rimRect, xRadius: rimRect.height * 0.5, yRadius: rimRect.height * 0.5).fill()

        NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.12, alpha: 0.88).setFill()
        pillPath.fill()

        ctx.saveGState()
        pillPath.addClip()
        if hoveredMiniAction == .zoomToggle {
            NSColor.white.withAlphaComponent(0.18).setFill()
            geo.zoomRect.fill()
        } else if hoveredMiniAction == .remove {
            NSColor.systemRed.withAlphaComponent(0.36).setFill()
            geo.removeRect.fill()
        }

        let divX = floor(geo.pillRect.midX) + 0.5
        NSColor.white.withAlphaComponent(0.14).setStroke()
        let divPath = NSBezierPath()
        divPath.move(to: CGPoint(x: divX, y: geo.pillRect.minY + 5))
        divPath.line(to: CGPoint(x: divX, y: geo.pillRect.maxY - 5))
        divPath.lineWidth = 1.0
        divPath.stroke()
        ctx.restoreGState()

        NSColor.white.withAlphaComponent(0.20).setStroke()
        pillPath.lineWidth = 1.0
        pillPath.stroke()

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

        ctx.restoreGState()
    }

    private func drawQuickPeekOverlay(for item: CanvasItem, in ctx: CGContext, grayscale: Bool) {
        let alpha = quickPeekOpacity

        NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.07, alpha: 0.82 * alpha).setFill()
        bounds.fill()

        let backingScale = window?.backingScaleFactor ?? 2.0
        let maxSidePx = max(bounds.width, bounds.height) * backingScale * quickPeekZoom
        let cg = imageForDrawing(item: item, renderedPixels: max(maxSidePx, 1600), grayscale: grayscale)
        let drawRect = quickPeekImageDrawRect(for: item, image: cg)

        CanvasDrawingHelpers.drawStudioFrameBackdrop(
            in: drawRect,
            context: ctx,
            isDark: true,
            rotationDegrees: item.rotationDegrees,
            alpha: alpha
        )

        if let cg {
            let quality: CGInterpolationQuality = quickPeekZoom >= 3.5 ? .none : .medium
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

        ctx.saveGState()
        ctx.setAlpha(alpha)
        NSColor.white.withAlphaComponent(0.18).setStroke()
        let border = NSBezierPath(rect: drawRect.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1.0
        border.stroke()
        ctx.restoreGState()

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
            beginInteractiveNavigation()
            if isTrackpad {
                if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
                    let sign: CGFloat = invert ? -1.0 : 1.0
                    let factor = exp(event.scrollingDeltaY * 0.008 * sign)
                    zoomAt(viewPoint: cursor, factor: factor)
                } else {
                    clearManualNavigationState()
                    viewport.offsetX += Double(event.scrollingDeltaX)
                    viewport.offsetY += Double(event.scrollingDeltaY)
                    scheduleInteractiveViewportCommit()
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
            beginInteractiveNavigation()
            if event.modifierFlags.contains(.shift) {
                clearManualNavigationState()
                viewport.offsetX += Double(event.scrollingDeltaX)
                viewport.offsetY += Double(event.scrollingDeltaY)
                scheduleInteractiveViewportCommit()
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

        if event.phase == .ended || event.momentumPhase == .ended {
            commitViewportToStore(deferToNextRunLoop: false)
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
        beginInteractiveNavigation()
        zoomAt(viewPoint: cursor, factor: factor)
        if event.phase == .ended || event.phase == .cancelled {
            commitViewportToStore(deferToNextRunLoop: false)
        }
    }

    public override func rotate(with event: NSEvent) {
        guard quickPeekItemID == nil,
              let store,
              store.settings.enableTwoFingerRotate else {
            return
        }

        let cursor = convert(event.locationInWindow, from: nil)
        hoverPoint = cursor

        // Lock target IDs ONCE on gesture begin; never re-target mid-gesture if started on empty space
        if event.phase == .began || !hasLockedRotateGesture {
            hasLockedRotateGesture = true
            cancelPendingRightTapMenu()
            itemMorphs.removeAll()
            zoomRestoreState = nil

            var targets: Set<UUID> = []
            if selectedIDs.count >= 2 {
                targets = Set(localItems.filter { selectedIDs.contains($0.id) && !$0.isLocked }.map(\.id))
            } else if let hit = hitTestItem(atViewPoint: cursor), !hit.isLocked {
                targets = [hit.id]
                if selectedIDs != [hit.id] {
                    selectedIDs = [hit.id]
                    store.selectedCanvasItemIDs = selectedIDs
                }
            } else if selectedIDs.count == 1,
                      let sid = selectedIDs.first,
                      let item = localItems.first(where: { $0.id == sid && !$0.isLocked }) {
                targets = [item.id]
            }

            rotateTargetIDs = targets
            rawRotateAccumDegrees.removeAll()
            for item in localItems where targets.contains(item.id) {
                rawRotateAccumDegrees[item.id] = item.rotationDegrees
            }

            if let primaryID = targets.first,
               let primary = localItems.first(where: { $0.id == primaryID }) {
                let (_, initCard) = CanvasDrawingHelpers.magneticSnapRotation(primary.rotationDegrees, threshold: 3.0)
                lastRotateSnappedCardinal = initCard
            } else {
                lastRotateSnappedCardinal = nil
            }

            isRotatingWithTrackpad = !targets.isEmpty
            if isRotatingWithTrackpad {
                setHoveredItem(nil, action: nil)
            }
        }

        let deltaCW = -Double(event.rotation)
        if abs(deltaCW) > 0.0001 && !rotateTargetIDs.isEmpty {
            let bypassSnap = event.modifierFlags.contains(.option)
            var handledPrimaryHUD = false

            for idx in localItems.indices where rotateTargetIDs.contains(localItems[idx].id) {
                let id = localItems[idx].id
                let raw = (rawRotateAccumDegrees[id] ?? localItems[idx].rotationDegrees) + deltaCW
                rawRotateAccumDegrees[id] = raw

                let (snappedDeg, cardinal) = CanvasDrawingHelpers.magneticSnapRotation(
                    raw,
                    threshold: 3.0,
                    bypass: bypassSnap
                )
                localItems[idx].rotationDegrees = snappedDeg

                if !handledPrimaryHUD {
                    handledPrimaryHUD = true
                    if let card = cardinal, card != lastRotateSnappedCardinal {
                        SoundEffectService.shared.play(.snap)
                    }
                    lastRotateSnappedCardinal = cardinal
                    activeRotateHUDDegrees = snappedDeg
                    activeRotateHUDIsSnapped = (cardinal != nil)
                }
            }
            needsDisplay = true
        }

        if event.phase == .ended || event.phase == .cancelled {
            let committedTargets = rotateTargetIDs
            let finalRotations = Dictionary(
                uniqueKeysWithValues: localItems
                    .filter { committedTargets.contains($0.id) }
                    .map { ($0.id, $0.rotationDegrees) }
            )
            resetTrackpadRotateState()

            if !finalRotations.isEmpty {
                store.commitCanvasMutation(recordUndo: true) { doc in
                    for i in doc.items.indices {
                        if let rot = finalRotations[doc.items[i].id] {
                            doc.items[i].rotationDegrees = rot
                        }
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

        if let pillHit = hitTestHoverMiniPill(at: pt) {
            setHoveredItem(pillHit.item.id, action: pillHit.action)
        } else if let hit = hitTestItem(atViewPoint: pt) {
            setHoveredItem(hit.id, action: nil)
        } else {
            setHoveredItem(nil, action: nil)
        }
        updateCursor()
    }

    public override func mouseExited(with event: NSEvent) {
        hoverPoint = nil
        let hadHover = (hoveredItemID != nil || hoveredMiniAction != nil || isHoveringQuickPeekClose)
        setHoveredItem(nil, action: nil)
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

    @objc public func copy(_ sender: Any?) {
        let targets = localItems.filter { selectedIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        let pb = NSPasteboard.general
        let fileURLs = targets.compactMap { $0.source.fileURL as NSURL? }
        if !fileURLs.isEmpty {
            pb.clearContents()
            pb.writeObjects(fileURLs)
        } else if let first = targets.first,
                  let cg = bestCachedImage(for: first.source.canonicalKey, grayscale: false) {
            pb.clearContents()
            let nsImg = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            pb.writeObjects([nsImg])
        }
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        cancelPendingRightTapMenu()
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt

        if store?.isColorPickerActive == true {
            sampleColor(atViewPoint: pt)
            needsDisplay = true
            return
        }

        if let peekItem = activeQuickPeekItem() {
            if quickPeekCloseButtonRect().contains(pt) {
                store?.dismissCanvasQuickPeek()
                return
            }
            let cg = bestCachedImage(for: peekItem.source.canonicalKey, grayscale: false)
            let drawRect = quickPeekImageDrawRect(for: peekItem, image: cg)
            if !drawRect.contains(pt) {
                store?.dismissCanvasQuickPeek()
                return
            }
            if event.clickCount >= 2 {
                if event.clickCount % 2 == 0 {
                    toggleQuickPeek100OrFit(at: pt, item: peekItem, image: cg)
                }
                return
            }
            if quickPeekZoom > 1.02 {
                isDraggingQuickPeek = true
                lastQuickPeekDragPoint = pt
                updateCursor()
            }
            return
        }

        if isSpacePressed {
            clearManualNavigationState()
            spaceDidPan = true
            interaction = .panning(lastViewPoint: pt)
            updateCursor()
            return
        }

        if let pillHit = hitTestHoverMiniPill(at: pt) {
            switch pillHit.action {
            case .zoomToggle:
                selectedIDs = [pillHit.item.id]
                store?.selectedCanvasItemIDs = selectedIDs
                toggleDoubleClickZoom(for: pillHit.item)
            case .remove:
                setHoveredItem(nil, action: nil)
                if zoomRestoreState?.itemID == pillHit.item.id {
                    zoomRestoreState = nil
                }
                store?.removeCanvasItems(ids: [pillHit.item.id])
            }
            needsDisplay = true
            return
        }

        if event.clickCount >= 2 {
            interaction = .none
            if event.clickCount % 2 == 0 {
                if let hit = hitTestItem(atViewPoint: pt) {
                    selectedIDs = [hit.id]
                    store?.selectedCanvasItemIDs = selectedIDs
                    toggleDoubleClickZoom(for: hit)
                } else {
                    fitSceneToViewport(animated: true)
                }
            }
            return
        }

        if let handleHit = hitTestHandles(atViewPoint: pt) {
            itemMorphs.removeAll()
            if handleHit.isRotate {
                let centerView = worldToView(handleHit.item.center)
                let startAngle = atan2(Double(pt.y - centerView.y), Double(pt.x - centerView.x))
                let (_, initCard) = CanvasDrawingHelpers.magneticSnapRotation(handleHit.item.rotationDegrees, threshold: 3.0)
                interaction = .rotatingItem(
                    itemID: handleHit.item.id,
                    startViewPoint: pt,
                    initialRotation: handleHit.item.rotationDegrees,
                    startAngleRadians: startAngle,
                    lastSnappedCardinal: initCard,
                    didMove: false
                )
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
                    startViewPoint: pt,
                    initialItem: handleHit.item,
                    oppositeWorldCorner: oppWorld,
                    didMove: false
                )
                return
            }
        }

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
                startViewPoint: pt,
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
                additive: isAdditive,
                didExceedThreshold: false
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
            beginInteractiveNavigation()
            clearManualNavigationState()
            viewport.offsetX += Double(pt.x - lastPt.x)
            viewport.offsetY += Double(pt.y - lastPt.y)
            interaction = .panning(lastViewPoint: pt)
            scheduleInteractiveViewportCommit()
            needsDisplay = true

        case .draggingItems(let startViewPt, let startWorld, let initialPositions, let didMove):
            if !didMove {
                guard hypot(pt.x - startViewPt.x, pt.y - startViewPt.y) >= dragHysteresisPt else { return }
                itemMorphs.removeAll()
                zoomRestoreState = nil
            }
            beginInteractiveNavigation()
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
                startViewPoint: startViewPt,
                startWorldPoint: startWorld,
                initialPositions: initialPositions,
                didMove: true
            )
            needsDisplay = true

        case .resizingItem(let itemID, let corner, let startViewPt, let initialItem, let oppWorld, let didMove):
            if !didMove {
                guard hypot(pt.x - startViewPt.x, pt.y - startViewPt.y) >= dragHysteresisPt else { return }
                itemMorphs.removeAll()
                zoomRestoreState = nil
            }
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
                startViewPoint: startViewPt,
                initialItem: initialItem,
                oppositeWorldCorner: oppWorld,
                didMove: true
            )
            needsDisplay = true

        case .rotatingItem(let itemID, let startViewPt, let initialRot, let startAngle, let lastSnap, let didMove):
            if !didMove {
                guard hypot(pt.x - startViewPt.x, pt.y - startViewPt.y) >= dragHysteresisPt else { return }
                itemMorphs.removeAll()
                zoomRestoreState = nil
            }
            guard let idx = localItems.firstIndex(where: { $0.id == itemID }) else { return }
            let centerView = worldToView(localItems[idx].center)
            let currAngle = atan2(Double(pt.y - centerView.y), Double(pt.x - centerView.x))
            let deltaDeg = (currAngle - startAngle) * 180.0 / .pi
            let rawDeg = initialRot + deltaDeg

            var finalDeg: Double
            var nextSnap: Int? = nil
            if event.modifierFlags.contains(.shift) {
                finalDeg = CanvasDrawingHelpers.normalizedAngle360((rawDeg / 15.0).rounded() * 15.0)
                if [0, 90, 180, 270].contains(Int(finalDeg.rounded()) % 360) {
                    nextSnap = Int(finalDeg.rounded()) % 360
                }
            } else {
                let (snapped, card) = CanvasDrawingHelpers.magneticSnapRotation(
                    rawDeg,
                    threshold: 3.0,
                    bypass: event.modifierFlags.contains(.option)
                )
                finalDeg = snapped
                nextSnap = card
            }
            if let card = nextSnap, card != lastSnap {
                SoundEffectService.shared.play(.snap)
            }

            localItems[idx].rotationDegrees = finalDeg
            activeRotateHUDDegrees = finalDeg
            activeRotateHUDIsSnapped = (nextSnap != nil)
            interaction = .rotatingItem(
                itemID: itemID,
                startViewPoint: startViewPt,
                initialRotation: initialRot,
                startAngleRadians: startAngle,
                lastSnappedCardinal: nextSnap,
                didMove: true
            )
            needsDisplay = true

        case .marquee(let startPt, _, let initSel, let additive, let didExceed):
            let exceeded = didExceed || hypot(pt.x - startPt.x, pt.y - startPt.y) >= dragHysteresisPt
            guard exceeded else { return }
            interaction = .marquee(
                startViewPoint: startPt,
                currentViewPoint: pt,
                initialSelection: initSel,
                additive: additive,
                didExceedThreshold: true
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
        activeRotateHUDIsSnapped = false

        switch finished {
        case .panning:
            commitViewportToStore(deferToNextRunLoop: false)

        case .draggingItems(_, _, _, let didMove) where didMove:
            let finalItems = Dictionary(uniqueKeysWithValues: localItems.map { ($0.id, $0) })
            store?.commitCanvasMutation(recordUndo: true) { doc in
                for i in doc.items.indices {
                    if let updated = finalItems[doc.items[i].id] {
                        doc.items[i].x = updated.x
                        doc.items[i].y = updated.y
                    }
                }
            }

        case .resizingItem(let itemID, _, _, _, _, let didMove) where didMove:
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

        case .rotatingItem(let itemID, _, _, _, _, let didMove) where didMove:
            if let updated = localItems.first(where: { $0.id == itemID }) {
                store?.commitCanvasMutation(recordUndo: true) { doc in
                    if let i = doc.items.firstIndex(where: { $0.id == itemID }) {
                        doc.items[i].rotationDegrees = updated.rotationDegrees
                    }
                }
            }

        case .marquee(_, _, _, _, let didExceed) where didExceed:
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
        beginInteractiveNavigation()
        viewport.offsetX += Double(pt.x - lastPt.x)
        viewport.offsetY += Double(pt.y - lastPt.y)
        interaction = .panning(lastViewPoint: pt)
        scheduleInteractiveViewportCommit()
        needsDisplay = true
    }

    public override func otherMouseUp(with event: NSEvent) {
        if case .panning = interaction {
            commitViewportToStore(deferToNextRunLoop: false)
        }
        isDraggingQuickPeek = false
        interaction = .none
        updateCursor()
    }

    // MARK: - Right-Click & Two-Finger Double-Tap Remove (220ms Smart Zone + Cooldown)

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

        let now = CACurrentMediaTime()
        let pt = convert(event.locationInWindow, from: nil)
        let enableDoubleTapRemove = store?.settings.enableTwoFingerDoubleTapRemove ?? true

        if enableDoubleTapRemove && (now - lastRightRemoveTime) < postRightRemoveCooldown {
            cancelPendingRightTapMenu()
            return
        }

        if !enableDoubleTapRemove || event.modifierFlags.contains(.control) {
            cancelPendingRightTapMenu()
            showContextMenu(for: event)
            return
        }

        guard let hit = hitTestItem(atViewPoint: pt) else {
            cancelPendingRightTapMenu()
            showContextMenu(for: event)
            return
        }

        let isSecondTapOnSameItem = (pendingRightTapItemID == hit.id)
            && ((now - pendingRightTapTime) <= (rightTapDisambiguationWindow + 0.03) || event.clickCount >= 2)

        if isSecondTapOnSameItem {
            cancelPendingRightTapMenu()
            lastRightRemoveTime = now
            if hoveredItemID == hit.id {
                setHoveredItem(nil, action: nil)
            }
            if zoomRestoreState?.itemID == hit.id {
                zoomRestoreState = nil
            }
            store?.removeCanvasItems(ids: [hit.id])
            needsDisplay = true
            return
        }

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
                guard self.localItems.contains(where: { $0.id == targetItemID }) else { return }
                self.showContextMenu(for: savedEvent)
            }
        }
    }

    private func showContextMenu(for event: NSEvent) {
        guard let contextMenu = menu(for: event) else { return }
        NSMenu.popUpContextMenu(contextMenu, with: event, for: self)
    }

    // MARK: - Keyboard Handling (ShortcutManager Integrated, Zero System Beeps)

    public override func keyDown(with event: NSEvent) {
        cancelPendingRightTapMenu()
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if event.keyCode == 53 {
            if quickPeekItemID != nil {
                store?.dismissCanvasQuickPeek()
            } else if store?.isColorPickerActive == true {
                store?.toggleColorPicker()
            } else if !selectedIDs.isEmpty {
                selectedIDs.removeAll()
                store?.selectedCanvasItemIDs = []
                needsDisplay = true
            } else if store?.isCanvasPureFullscreen == true {
                store?.exitCanvasPureFullscreen()
            }
            return
        }

        if event.keyCode == 49 && mods.isEmpty {
            if !event.isARepeat {
                isSpacePressed = true
                spaceDidPan = false
                spaceDownTime = CACurrentMediaTime()
                updateCursor()
            }
            return
        }

        let canvasAllowed: Set<ShortcutAction> = [
            .canvasFitScene,
            .canvasGridArrange,
            .canvasNormalizeSize,
            .canvasRemoveSelected,
            .canvasQuickPeek,
            .toggleCanvasPureFullscreen,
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
            case .toggleCanvasPureFullscreen:
                store?.toggleCanvasPureFullscreen()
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

        if event.keyCode == 117 && quickPeekItemID == nil {
            store?.removeSelectedCanvasItems()
            return
        }

        if let chars = event.charactersIgnoringModifiers?.lowercased() {
            if mods == .command {
                switch chars {
                case "z":
                    store?.undoCanvas()
                    return
                case "a":
                    selectAll(nil)
                    return
                case "c":
                    copy(nil)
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
        }

        // Never fall through unhandled non-command/non-control keys into super.keyDown (prevents NSBeep)
        if mods.intersection([.command, .control]).isEmpty {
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

    // MARK: - Drag & Drop (Finder Files/Folders/ZIP/CBZ/.looop + Internal Media IDs)

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let hasMediaIDs = !extractDroppedMediaIDs(from: sender).isEmpty
        let hasURLs = !extractDroppedURLs(from: sender).isEmpty
        guard hasMediaIDs || hasURLs else { return [] }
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

        guard let store else { return false }
        let dropViewPt = convert(sender.draggingLocation, from: nil)
        let worldPt = viewToWorld(dropViewPt)

        // 1. Prefer internal LoopView media-IDs payload (supports archive entries & multi-select!)
        let droppedIDs = extractDroppedMediaIDs(from: sender)
        if !droppedIDs.isEmpty {
            let idSet = Set(droppedIDs)
            let matched = store.allItems.filter { idSet.contains($0.id) }
            if !matched.isEmpty {
                store.addMediaItemsToCanvas(
                    matched,
                    at: worldPt,
                    switchToCanvas: false,
                    showFeedback: true,
                    autoFit: false
                )
                return true
            }
        }

        // 2. Fallback to file URLs (Finder or cross-window file drag)
        let urls = extractDroppedURLs(from: sender)
        guard !urls.isEmpty else { return false }
        store.addURLsToCanvas(urls, at: worldPt, autoFitIfEmptyOrRequested: false, showFeedback: true)
        return true
    }

    private func extractDroppedMediaIDs(from info: NSDraggingInfo) -> [String] {
        let pb = info.draggingPasteboard
        guard let items = pb.pasteboardItems else { return [] }
        var collected: [String] = []
        for item in items {
            if let str = item.string(forType: .string),
               str.hasPrefix(Self.mediaIDsPasteboardPrefix) {
                let jsonPart = String(str.dropFirst(Self.mediaIDsPasteboardPrefix.count))
                if let data = jsonPart.data(using: .utf8),
                   let ids = try? JSONDecoder().decode([String].self, from: data) {
                    collected.append(contentsOf: ids)
                }
            }
        }
        return collected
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
