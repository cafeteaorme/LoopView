import AppKit
import CoreGraphics
import Foundation

/// Native AppKit dual-image comparison viewport supporting Side-by-Side (with optional synchronized
/// zoom & pan) and Split Curtain Slider modes, with full Magic Trackpad gestures, grayscale toggle,
/// live eyedropper sampling, double-click 100% / Fit toggling, strict dirty-checking, and non-blocking loading spinner.
@MainActor
public final class CompareViewportNSView: NSView {
    private struct PaneCamera {
        /// Multiplier relative to Fit-to-pane scale (`1.0` = Fit).
        var zoomMultiplier: CGFloat = 1.0
        /// Offset in view points from pane center.
        var pan: CGPoint = .zero
    }

    private enum DragMode {
        case none
        case curtain
        case panLeft(startPoint: CGPoint, lastPoint: CGPoint, didMove: Bool)
        case panRight(startPoint: CGPoint, lastPoint: CGPoint, didMove: Bool)
    }

    private struct DualCameraAnimation {
        var leftLogZoom: AppleSpring1D
        var leftPanX: AppleSpring1D
        var leftPanY: AppleSpring1D
        var rightLogZoom: AppleSpring1D
        var rightPanX: AppleSpring1D
        var rightPanY: AppleSpring1D
        var lastTimestamp: CFTimeInterval
        let deferStoreSync: Bool

        var targetLeft: PaneCamera {
            PaneCamera(zoomMultiplier: exp(leftLogZoom.target), pan: CGPoint(x: leftPanX.target, y: leftPanY.target))
        }
        var targetRight: PaneCamera {
            PaneCamera(zoomMultiplier: exp(rightLogZoom.target), pan: CGPoint(x: rightPanX.target, y: rightPanY.target))
        }
        var isSettled: Bool {
            leftLogZoom.isSettled && leftPanX.isSettled && leftPanY.isSettled
                && rightLogZoom.isSettled && rightPanX.isSettled && rightPanY.isSettled
        }
    }

    // MARK: - State

    public weak var store: AppStore?
    private var isViewActive: Bool = true

    private var leftItemID: String?
    private var rightItemID: String?
    private var lastContainerPath: String?
    private var leftCGImage: CGImage?
    private var rightCGImage: CGImage?
    private var leftIsFullRes: Bool = false
    private var rightIsFullRes: Bool = false
    private var leftGrayCGImage: CGImage?
    private var rightGrayCGImage: CGImage?
    private var leftGrayIsFullRes: Bool = false
    private var rightGrayIsFullRes: Bool = false
    private var leftGrayInFlightKey: String?
    private var rightGrayInFlightKey: String?
    private var leftLoadTask: Task<Void, Never>?
    private var rightLoadTask: Task<Void, Never>?

    private var leftCamera = PaneCamera()
    private var rightCamera = PaneCamera()
    private var rawPinchZoomLeft: CGFloat = 1.0
    private var rawPinchZoomRight: CGFloat = 1.0
    private var isPinchingCompare: Bool = false
    private var curtainFraction: CGFloat = 0.5
    private var lastResetTrigger: Int = 0
    private var isSyncingCurtainToStore: Bool = false
    private var lastCurtainStoreSyncTime: CFTimeInterval = 0
    private var lastZoomStoreSyncTime: CFTimeInterval = 0

    // Dirty-check cache to prevent unconditional redraws on unrelated AppStore publishes
    private var lastSyncedLayoutMode: CompareLayoutMode?
    private var lastSyncedSyncZoom: Bool?
    private var lastSyncedGrayscale: Bool?
    private var lastSyncedColorPicker: Bool?
    private var lastSyncedPickedColor: PickedColor?
    private var lastSyncedAppearance: AppAppearance?

    // Non-blocking loading spinner & 200ms smooth double-click zoom animation
    private var spinnerTimer: Timer?
    private var spinnerPhase: CGFloat = 0
    private var cameraAnimation: DualCameraAnimation?
    private var cameraAnimationTimer: Timer?

    private var dragMode: DragMode = .none
    private var isSpacePressed: Bool = false
    private var hoverPoint: CGPoint?
    private var trackingAreaRef: NSTrackingArea?
    private var languageObserver: NSObjectProtocol?

    private let minZoomMult: CGFloat = 0.25
    private let maxZoomMult: CGFloat = 32.0
    private let curtainHitHalfWidth: CGFloat = 14.0
    private let dragHysteresisPt: CGFloat = 4.0
    private let zoomAnimationDuration: CFTimeInterval = 0.20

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
        leftLoadTask?.cancel()
        rightLoadTask?.cancel()
        spinnerTimer?.invalidate()
        cameraAnimationTimer?.invalidate()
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
            stopSpinner()
            cancelCameraAnimation()
            dragMode = .none
            isSpacePressed = false
            hoverPoint = nil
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
            updateSpinnerState()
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
            updateSpinnerState()
        } else {
            stopSpinner()
            cancelCameraAnimation()
        }
    }

    // MARK: - Loading Spinner Lifecycle

    private var needsLoadingSpinner: Bool {
        isViewActive && ((leftItemID != nil && leftCGImage == nil) || (rightItemID != nil && rightCGImage == nil))
    }

    private func updateSpinnerState() {
        guard window != nil, needsLoadingSpinner else {
            stopSpinner()
            return
        }
        guard spinnerTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !self.needsLoadingSpinner || self.window == nil {
                    self.stopSpinner()
                    return
                }
                self.spinnerPhase = (self.spinnerPhase + 0.045).truncatingRemainder(dividingBy: 1.0)
                self.needsDisplay = true
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        spinnerTimer = timer
    }

    private func stopSpinner() {
        spinnerTimer?.invalidate()
        spinnerTimer = nil
    }

    // MARK: - Sync from AppStore (Strict Dirty Check)

    public func syncFromStore(_ store: AppStore) {
        self.store = store
        var dirty = false

        let newContainerPath = store.currentContainerURL?.standardizedFileURL.path
        let containerChanged = (newContainerPath != lastContainerPath)
        lastContainerPath = newContainerPath

        let leftChanged = (store.compareLeftItem?.id != leftItemID)
        if leftChanged {
            leftItemID = store.compareLeftItem?.id
            loadImage(for: store.compareLeftItem, isLeft: true)
            dirty = true
        }

        let rightChanged = (store.compareRightItem?.id != rightItemID)
        if rightChanged {
            rightItemID = store.compareRightItem?.id
            loadImage(for: store.compareRightItem, isLeft: false)
            dirty = true
        }

        if (leftChanged && rightChanged) || (containerChanged && (leftChanged || rightChanged)) {
            resetView(deferStoreSync: true, animated: false)
            dirty = true
        }

        if !isSyncingCurtainToStore {
            let clamped = CGFloat(min(max(store.compareCurtainPosition, 0.03), 0.97))
            if abs(clamped - curtainFraction) > 0.002 {
                curtainFraction = clamped
                dirty = true
            }
        }

        if store.compareResetViewTrigger != lastResetTrigger {
            lastResetTrigger = store.compareResetViewTrigger
            resetView(deferStoreSync: true, animated: true)
            dirty = true
        }

        if lastSyncedLayoutMode != store.compareLayoutMode {
            lastSyncedLayoutMode = store.compareLayoutMode
            dirty = true
        }
        if lastSyncedSyncZoom != store.settings.compareSyncZoom {
            lastSyncedSyncZoom = store.settings.compareSyncZoom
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
        if store.isColorPickerActive && lastSyncedPickedColor != store.pickedColor {
            lastSyncedPickedColor = store.pickedColor
            dirty = true
        }
        if lastSyncedAppearance != store.settings.appearance {
            lastSyncedAppearance = store.settings.appearance
            dirty = true
        }

        if store.isGrayscalePreview {
            ensureGrayscaleCache(isLeft: true)
            ensureGrayscaleCache(isLeft: false)
        }

        updateSpinnerState()
        if dirty {
            updateCursor()
            needsDisplay = true
        }
    }

    private func loadImage(for item: MediaItem?, isLeft: Bool) {
        if isLeft {
            leftLoadTask?.cancel()
            leftCGImage = nil
            leftIsFullRes = false
            leftGrayCGImage = nil
            leftGrayIsFullRes = false
            leftGrayInFlightKey = nil
        } else {
            rightLoadTask?.cancel()
            rightCGImage = nil
            rightIsFullRes = false
            rightGrayCGImage = nil
            rightGrayIsFullRes = false
            rightGrayInFlightKey = nil
        }

        guard let item else {
            updateSpinnerState()
            needsDisplay = true
            return
        }

        let loader = store?.imageLoader ?? ImageLoaderService.shared
        let source = item.source
        let targetID = item.id
        let needGray = store?.isGrayscalePreview ?? false

        let task = Task { [weak self] in
            // Fast screen-sized preview first (<= 1600px)
            if let quick = await loader.loadCGImage(for: source, maxPixelSize: 1600) {
                guard !Task.isCancelled else { return }
                let quickGray: CGImage? = needGray
                    ? await Task.detached(priority: .userInitiated) { loader.makeGrayscaleImage(from: quick) }.value
                    : nil
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if isLeft, self.leftItemID == targetID, !self.leftIsFullRes {
                        self.leftCGImage = quick
                        if let quickGray, !self.leftGrayIsFullRes {
                            self.leftGrayCGImage = quickGray
                        }
                        self.updateSpinnerState()
                        self.needsDisplay = true
                    } else if !isLeft, self.rightItemID == targetID, !self.rightIsFullRes {
                        self.rightCGImage = quick
                        if let quickGray, !self.rightGrayIsFullRes {
                            self.rightGrayCGImage = quickGray
                        }
                        self.updateSpinnerState()
                        self.needsDisplay = true
                    }
                }
            }

            // Full resolution decode
            guard let full = await loader.loadCGImage(for: source, maxPixelSize: nil) else { return }
            guard !Task.isCancelled else { return }

            let fullGray: CGImage? = needGray
                ? await Task.detached(priority: .userInitiated) { loader.makeGrayscaleImage(from: full) }.value
                : nil
            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self else { return }
                if isLeft, self.leftItemID == targetID {
                    self.leftCGImage = full
                    self.leftIsFullRes = true
                    if let fullGray {
                        self.leftGrayCGImage = fullGray
                        self.leftGrayIsFullRes = true
                    }
                    self.updateSpinnerState()
                    self.needsDisplay = true
                } else if !isLeft, self.rightItemID == targetID {
                    self.rightCGImage = full
                    self.rightIsFullRes = true
                    if let fullGray {
                        self.rightGrayCGImage = fullGray
                        self.rightGrayIsFullRes = true
                    }
                    self.updateSpinnerState()
                    self.needsDisplay = true
                }
            }
        }

        if isLeft {
            leftLoadTask = task
        } else {
            rightLoadTask = task
        }
        updateSpinnerState()
    }

    private func ensureGrayscaleCache(isLeft: Bool) {
        let loader = store?.imageLoader ?? ImageLoaderService.shared
        if isLeft {
            guard let src = leftCGImage, let targetID = leftItemID else { return }
            let wantFull = leftIsFullRes
            if leftGrayCGImage != nil && (leftGrayIsFullRes || !wantFull) { return }
            let key = "\(targetID)#\(wantFull)"
            guard leftGrayInFlightKey != key else { return }
            leftGrayInFlightKey = key

            Task.detached(priority: .userInitiated) {
                let gray = loader.makeGrayscaleImage(from: src)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if self.leftGrayInFlightKey == key {
                        self.leftGrayInFlightKey = nil
                    }
                    guard self.leftItemID == targetID else { return }
                    if self.leftGrayIsFullRes && !wantFull { return }
                    self.leftGrayCGImage = gray
                    if wantFull { self.leftGrayIsFullRes = true }
                    self.needsDisplay = true
                }
            }
        } else {
            guard let src = rightCGImage, let targetID = rightItemID else { return }
            let wantFull = rightIsFullRes
            if rightGrayCGImage != nil && (rightGrayIsFullRes || !wantFull) { return }
            let key = "\(targetID)#\(wantFull)"
            guard rightGrayInFlightKey != key else { return }
            rightGrayInFlightKey = key

            Task.detached(priority: .userInitiated) {
                let gray = loader.makeGrayscaleImage(from: src)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if self.rightGrayInFlightKey == key {
                        self.rightGrayInFlightKey = nil
                    }
                    guard self.rightItemID == targetID else { return }
                    if self.rightGrayIsFullRes && !wantFull { return }
                    self.rightGrayCGImage = gray
                    if wantFull { self.rightGrayIsFullRes = true }
                    self.needsDisplay = true
                }
            }
        }
    }

    // MARK: - Pane Geometry

    private var layoutMode: CompareLayoutMode {
        store?.compareLayoutMode ?? .sideBySide
    }

    private var isSynced: Bool {
        layoutMode == .splitCurtain || (store?.settings.compareSyncZoom ?? true)
    }

    private func leftPaneRect() -> CGRect {
        switch layoutMode {
        case .sideBySide:
            let half = floor(bounds.width * 0.5)
            return CGRect(x: 0, y: 0, width: max(half - 0.5, 1), height: bounds.height)
        case .splitCurtain:
            return bounds
        }
    }

    private func rightPaneRect() -> CGRect {
        switch layoutMode {
        case .sideBySide:
            let half = floor(bounds.width * 0.5)
            return CGRect(x: half + 0.5, y: 0, width: max(bounds.width - half - 0.5, 1), height: bounds.height)
        case .splitCurtain:
            return bounds
        }
    }

    private func curtainX() -> CGFloat {
        bounds.width * curtainFraction
    }

    private func fitScale(for image: CGImage, in paneRect: CGRect, inset: CGFloat = 24) -> CGFloat {
        let availW = max(paneRect.width - inset * 2, 20)
        let availH = max(paneRect.height - inset * 2, 20)
        let imgW = max(CGFloat(image.width), 1)
        let imgH = max(CGFloat(image.height), 1)
        return min(availW / imgW, availH / imgH)
    }

    private func imageDrawRect(for image: CGImage, in paneRect: CGRect, camera: PaneCamera) -> CGRect {
        let baseScale = fitScale(for: image, in: paneRect)
        let effectiveScale = baseScale * camera.zoomMultiplier
        let w = CGFloat(image.width) * effectiveScale
        let h = CGFloat(image.height) * effectiveScale
        let cx = paneRect.midX + camera.pan.x
        let cy = paneRect.midY + camera.pan.y
        return CGRect(x: cx - w * 0.5, y: cy - h * 0.5, width: w, height: h)
    }

    private func isPointInLeftPane(_ pt: CGPoint) -> Bool {
        switch layoutMode {
        case .sideBySide:
            return pt.x <= bounds.midX
        case .splitCurtain:
            return pt.x <= curtainX()
        }
    }

    // MARK: - Camera Manipulation & Smooth 200ms Zoom Animation

    private func cancelCameraAnimation() {
        cameraAnimation = nil
        cameraAnimationTimer?.invalidate()
        cameraAnimationTimer = nil
    }

    private func animateCameras(
        toLeft targetLeft: PaneCamera,
        toRight targetRight: PaneCamera,
        animated: Bool,
        response: CGFloat = 0.32,
        dampingRatio: CGFloat = 0.88,
        deferStoreSync: Bool = false
    ) {
        let shouldAnimate = animated && (store?.animationsEnabled ?? true) && bounds.width > 20 && bounds.height > 20
        guard shouldAnimate else {
            cancelCameraAnimation()
            leftCamera = targetLeft
            rightCamera = targetRight
            syncZoomPercentToStore(deferToNextRunLoop: deferStoreSync, force: true)
            needsDisplay = true
            return
        }

        let prev = cameraAnimation
        cameraAnimation = DualCameraAnimation(
            leftLogZoom: AppleSpring1D(value: log(max(leftCamera.zoomMultiplier, 0.05)), target: log(max(targetLeft.zoomMultiplier, 0.05)), velocity: prev?.leftLogZoom.velocity ?? 0, response: response, dampingRatio: dampingRatio),
            leftPanX: AppleSpring1D(value: leftCamera.pan.x, target: targetLeft.pan.x, velocity: prev?.leftPanX.velocity ?? 0, response: response, dampingRatio: dampingRatio),
            leftPanY: AppleSpring1D(value: leftCamera.pan.y, target: targetLeft.pan.y, velocity: prev?.leftPanY.velocity ?? 0, response: response, dampingRatio: dampingRatio),
            rightLogZoom: AppleSpring1D(value: log(max(rightCamera.zoomMultiplier, 0.05)), target: log(max(targetRight.zoomMultiplier, 0.05)), velocity: prev?.rightLogZoom.velocity ?? 0, response: response, dampingRatio: dampingRatio),
            rightPanX: AppleSpring1D(value: rightCamera.pan.x, target: targetRight.pan.x, velocity: prev?.rightPanX.velocity ?? 0, response: response, dampingRatio: dampingRatio),
            rightPanY: AppleSpring1D(value: rightCamera.pan.y, target: targetRight.pan.y, velocity: prev?.rightPanY.velocity ?? 0, response: response, dampingRatio: dampingRatio),
            lastTimestamp: CACurrentMediaTime(),
            deferStoreSync: deferStoreSync
        )
        if cameraAnimationTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.stepCameraAnimation()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            cameraAnimationTimer = timer
        }
    }

    private func stepCameraAnimation() {
        guard var anim = cameraAnimation else {
            cancelCameraAnimation()
            return
        }
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(max(now - anim.lastTimestamp, 1.0 / 240.0), 0.04))
        anim.lastTimestamp = now

        anim.leftLogZoom.step(dt: dt)
        anim.leftPanX.step(dt: dt)
        anim.leftPanY.step(dt: dt)
        anim.rightLogZoom.step(dt: dt)
        anim.rightPanX.step(dt: dt)
        anim.rightPanY.step(dt: dt)

        leftCamera = PaneCamera(zoomMultiplier: exp(anim.leftLogZoom.value), pan: CGPoint(x: anim.leftPanX.value, y: anim.leftPanY.value))
        rightCamera = PaneCamera(zoomMultiplier: exp(anim.rightLogZoom.value), pan: CGPoint(x: anim.rightPanX.value, y: anim.rightPanY.value))

        if anim.isSettled {
            leftCamera = anim.targetLeft
            rightCamera = anim.targetRight
            let deferSync = anim.deferStoreSync
            cancelCameraAnimation()
            syncZoomPercentToStore(deferToNextRunLoop: deferSync, force: true)
            needsDisplay = true
            return
        }
        cameraAnimation = anim
        syncZoomPercentToStore(deferToNextRunLoop: anim.deferStoreSync, force: false)
        needsDisplay = true
    }

    private func bounceBackCompareIfNeeded() {
        let clampedL = min(max(leftCamera.zoomMultiplier, 1.0), maxZoomMult)
        let clampedR = min(max(rightCamera.zoomMultiplier, 1.0), maxZoomMult)
        let needL = abs(leftCamera.zoomMultiplier - clampedL) > 0.004
        let needR = abs(rightCamera.zoomMultiplier - clampedR) > 0.004
        if needL || needR {
            let targetL = PaneCamera(zoomMultiplier: clampedL, pan: clampedL <= 1.01 ? .zero : leftCamera.pan)
            let targetR = PaneCamera(zoomMultiplier: clampedR, pan: clampedR <= 1.01 ? .zero : rightCamera.pan)
            animateCameras(toLeft: targetL, toRight: targetR, animated: true, response: 0.34, dampingRatio: 0.85)
        }
    }

    private func resetView(deferStoreSync: Bool = false, animated: Bool = true) {
        animateCameras(
            toLeft: PaneCamera(),
            toRight: PaneCamera(),
            animated: animated,
            deferStoreSync: deferStoreSync
        )
    }

    private func applyZoom(factor: CGFloat, at viewPoint: CGPoint, allowRubberBand: Bool = false) {
        guard factor.isFinite, factor > 0 else { return }
        cancelCameraAnimation()

        if isSynced {
            let pane = isPointInLeftPane(viewPoint) ? leftPaneRect() : rightPaneRect()
            zoomCamera(&leftCamera, rawPinch: &rawPinchZoomLeft, in: pane, at: viewPoint, factor: factor, allowRubberBand: allowRubberBand)
            rightCamera = leftCamera
            rawPinchZoomRight = rawPinchZoomLeft
        } else if isPointInLeftPane(viewPoint) {
            zoomCamera(&leftCamera, rawPinch: &rawPinchZoomLeft, in: leftPaneRect(), at: viewPoint, factor: factor, allowRubberBand: allowRubberBand)
        } else {
            zoomCamera(&rightCamera, rawPinch: &rawPinchZoomRight, in: rightPaneRect(), at: viewPoint, factor: factor, allowRubberBand: allowRubberBand)
        }

        syncZoomPercentToStore(force: false)
        needsDisplay = true
    }

    private func zoomCamera(
        _ camera: inout PaneCamera,
        rawPinch: inout CGFloat,
        in pane: CGRect,
        at viewPoint: CGPoint,
        factor: CGFloat,
        allowRubberBand: Bool
    ) {
        let oldZoom = camera.zoomMultiplier
        let newZoom: CGFloat
        if allowRubberBand {
            rawPinch = max(rawPinch * factor, 0.2)
            newZoom = AppleSpringViewportPhysics.rubberBandZoom(rawZoom: rawPinch, minZoom: 1.0, maxZoom: maxZoomMult)
        } else {
            newZoom = min(max(oldZoom * factor, minZoomMult), maxZoomMult)
            rawPinch = newZoom
        }
        let ratio = newZoom / max(oldZoom, 0.0001)

        let relX = viewPoint.x - pane.midX
        let relY = viewPoint.y - pane.midY
        camera.pan.x = relX - (relX - camera.pan.x) * ratio
        camera.pan.y = relY - (relY - camera.pan.y) * ratio
        camera.zoomMultiplier = newZoom

        if newZoom <= 1.02 && factor < 1.0 {
            camera.pan.x *= 0.82
            camera.pan.y *= 0.82
        }
    }

    private func applyPan(dx: CGFloat, dy: CGFloat, at viewPoint: CGPoint) {
        cancelCameraAnimation()
        if isSynced {
            leftCamera.pan.x += dx
            leftCamera.pan.y += dy
            rightCamera = leftCamera
        } else if isPointInLeftPane(viewPoint) {
            leftCamera.pan.x += dx
            leftCamera.pan.y += dy
        } else {
            rightCamera.pan.x += dx
            rightCamera.pan.y += dy
        }
        needsDisplay = true
    }

    private func toggle100PercentOrFit(at viewPoint: CGPoint) {
        let targetLeft = isSynced || isPointInLeftPane(viewPoint)
        let pane = targetLeft ? leftPaneRect() : rightPaneRect()
        let refImage = targetLeft ? (leftCGImage ?? rightCGImage) : (rightCGImage ?? leftCGImage)
        let activeCamera = targetLeft
            ? (cameraAnimation?.targetLeft ?? leftCamera)
            : (cameraAnimation?.targetRight ?? rightCamera)

        if abs(activeCamera.zoomMultiplier - 1.0) > 0.08 {
            if isSynced {
                animateCameras(toLeft: PaneCamera(), toRight: PaneCamera(), animated: true)
            } else if targetLeft {
                animateCameras(toLeft: PaneCamera(), toRight: rightCamera, animated: true)
            } else {
                animateCameras(toLeft: leftCamera, toRight: PaneCamera(), animated: true)
            }
            return
        }

        guard let img = refImage else { return }
        let backingScale = window?.backingScaleFactor ?? 2.0
        let fitS = fitScale(for: img, in: pane)
        let actualPixelScale = 1.0 / max(backingScale, 1.0)
        let targetZoom = min(max(actualPixelScale / max(fitS, 0.001), 2.2), maxZoomMult)

        var nextCam = activeCamera
        var dummyRaw = nextCam.zoomMultiplier
        let factor = targetZoom / max(activeCamera.zoomMultiplier, 0.001)
        zoomCamera(&nextCam, rawPinch: &dummyRaw, in: pane, at: viewPoint, factor: factor, allowRubberBand: false)

        if isSynced {
            animateCameras(toLeft: nextCam, toRight: nextCam, animated: true)
        } else if targetLeft {
            animateCameras(toLeft: nextCam, toRight: rightCamera, animated: true)
        } else {
            animateCameras(toLeft: leftCamera, toRight: nextCam, animated: true)
        }
    }

    private func syncZoomPercentToStore(deferToNextRunLoop: Bool = false, force: Bool = false) {
        guard let store else { return }
        let now = CACurrentMediaTime()
        if !force && (now - lastZoomStoreSyncTime) < 0.10 {
            return
        }
        let pct = max(Int((leftCamera.zoomMultiplier * 100.0).rounded()), 1)
        guard store.hudState.compareZoomPercent != pct else { return }
        lastZoomStoreSyncTime = now
        if deferToNextRunLoop {
            DispatchQueue.main.async { [weak store] in
                if let store, store.hudState.compareZoomPercent != pct {
                    store.hudState.compareZoomPercent = pct
                }
            }
        } else {
            store.hudState.compareZoomPercent = pct
        }
    }

    private func syncCurtainToStore(force: Bool = false) {
        guard let store else { return }
        let now = CACurrentMediaTime()
        if !force && (now - lastCurtainStoreSyncTime) < 0.083 {
            return
        }
        lastCurtainStoreSyncTime = now
        isSyncingCurtainToStore = true
        store.compareCurtainPosition = Double(curtainFraction)
        isSyncingCurtainToStore = false
    }

    // MARK: - Eyedropper Sampling

    private func sampleColor(at viewPoint: CGPoint) {
        guard let store, store.isColorPickerActive else { return }

        let pickLeft = isPointInLeftPane(viewPoint)
        let image = pickLeft ? leftCGImage : rightCGImage
        let pane = pickLeft ? leftPaneRect() : rightPaneRect()
        let cam = isSynced ? leftCamera : (pickLeft ? leftCamera : rightCamera)

        guard let cg = image else { return }
        let drawRect = imageDrawRect(for: cg, in: pane, camera: cam)
        guard drawRect.contains(viewPoint), drawRect.width > 0, drawRect.height > 0 else { return }

        let normPt = CGPoint(
            x: (viewPoint.x - drawRect.minX) / drawRect.width,
            y: (viewPoint.y - drawRect.minY) / drawRect.height
        )
        if let picked = store.imageLoader.sampleColor(in: cg, atNormalizedPoint: normPt),
           picked != store.pickedColor {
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

        CanvasDrawingHelpers.studioBackgroundColor(isDark: isDark).setFill()
        bounds.fill()

        if store?.compareLeftItem == nil && store?.compareRightItem == nil {
            CanvasDrawingHelpers.drawEmptyState(
                in: bounds,
                symbolName: "rectangle.split.2x1",
                title: L10n.shared.t("compare.empty.title"),
                subtitle: L10n.shared.t("compare.empty.subtitle"),
                isDark: isDark
            )
            return
        }

        let grayscale = store?.isGrayscalePreview ?? false
        let leftRenderImg = grayscale ? (leftGrayCGImage ?? leftCGImage) : leftCGImage
        let rightRenderImg = grayscale ? (rightGrayCGImage ?? rightCGImage) : rightCGImage

        switch layoutMode {
        case .sideBySide:
            let lPane = leftPaneRect()
            let rPane = rightPaneRect()

            drawPane(
                image: leftRenderImg,
                hasItem: leftItemID != nil,
                in: lPane,
                clipRect: lPane,
                camera: leftCamera,
                context: ctx,
                isDark: isDark
            )
            drawPane(
                image: rightRenderImg,
                hasItem: rightItemID != nil,
                in: rPane,
                clipRect: rPane,
                camera: isSynced ? leftCamera : rightCamera,
                context: ctx,
                isDark: isDark
            )

            let midX = floor(bounds.width * 0.5) + 0.5
            ctx.saveGState()
            ctx.setStrokeColor(
                isDark
                    ? NSColor(calibratedWhite: 1.0, alpha: 0.14).cgColor
                    : NSColor(calibratedWhite: 0.0, alpha: 0.15).cgColor
            )
            ctx.setLineWidth(1.0)
            ctx.move(to: CGPoint(x: midX, y: 0))
            ctx.addLine(to: CGPoint(x: midX, y: bounds.height))
            ctx.strokePath()
            ctx.restoreGState()

            drawSlotBadge(isLeft: true, in: lPane, isDark: isDark)
            drawSlotBadge(isLeft: false, in: rPane, isDark: isDark)

        case .splitCurtain:
            let cx = curtainX()
            let leftClip = CGRect(x: 0, y: 0, width: cx, height: bounds.height)
            let rightClip = CGRect(x: cx, y: 0, width: max(bounds.width - cx, 0), height: bounds.height)

            drawPane(
                image: leftRenderImg,
                hasItem: leftItemID != nil,
                in: bounds,
                clipRect: leftClip,
                camera: leftCamera,
                context: ctx,
                isDark: isDark
            )
            drawPane(
                image: rightRenderImg,
                hasItem: rightItemID != nil,
                in: bounds,
                clipRect: rightClip,
                camera: leftCamera,
                context: ctx,
                isDark: isDark
            )

            drawCurtainHandle(atX: cx, in: ctx)

            drawSlotBadge(isLeft: true, in: bounds, isDark: isDark)
            drawSlotBadge(isLeft: false, in: bounds, isDark: isDark)
        }

        if store?.isColorPickerActive == true, let cursor = hoverPoint {
            CanvasDrawingHelpers.drawEyedropperHUD(
                at: cursor,
                in: bounds,
                pickedColor: store?.pickedColor
            )
        }
    }

    private func drawPane(
        image: CGImage?,
        hasItem: Bool,
        in paneRect: CGRect,
        clipRect: CGRect,
        camera: PaneCamera,
        context ctx: CGContext,
        isDark: Bool
    ) {
        ctx.saveGState()
        ctx.clip(to: clipRect)

        if let image {
            let rect = imageDrawRect(for: image, in: paneRect, camera: camera)
            let quality: CGInterpolationQuality = camera.zoomMultiplier >= 3.5 ? .none : .medium
            CanvasDrawingHelpers.drawStudioFrameBackdrop(in: rect, context: ctx, isDark: isDark)
            CanvasDrawingHelpers.drawFlippedCGImage(
                image,
                in: rect,
                context: ctx,
                interpolation: quality
            )
        } else if hasItem {
            CanvasDrawingHelpers.drawLoadingSpinner(in: paneRect, phase: spinnerPhase, isDark: isDark)
        } else {
            CanvasDrawingHelpers.drawEmptyState(
                in: paneRect,
                symbolName: "photo",
                title: L10n.shared.t("compare.noSlotImage"),
                subtitle: nil,
                isDark: isDark
            )
        }

        ctx.restoreGState()
    }

    private func drawSlotBadge(isLeft: Bool, in paneRect: CGRect, isDark: Bool) {
        let labelKey = isLeft ? "compare.leftBadge" : "compare.rightBadge"
        let prefix = L10n.shared.t(labelKey)
        let name = isLeft ? store?.compareLeftItem?.name : store?.compareRightItem?.name
        let text: String
        if let name, !name.isEmpty {
            let trimmed = name.count > 26 ? String(name.prefix(24)) + "..." : name
            text = "\(prefix)  \(trimmed)"
        } else {
            text = prefix
        }

        let accent = isLeft
            ? NSColor(calibratedRed: 0.25, green: 0.72, blue: 0.98, alpha: 1.0)
            : NSColor(calibratedRed: 0.68, green: 0.45, blue: 0.98, alpha: 1.0)

        let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
        let textW = (text as NSString).size(withAttributes: [.font: font]).width
        let pillW = textW + 20 + 14

        let origin: CGPoint
        if layoutMode == .splitCurtain && !isLeft {
            origin = CGPoint(x: max(paneRect.maxX - pillW - 14, 14), y: 14)
        } else {
            origin = CGPoint(x: paneRect.minX + 14, y: 14)
        }

        CanvasDrawingHelpers.drawStudioBadge(
            text: text,
            at: origin,
            accentColor: accent,
            isDark: isDark
        )
    }

    private func drawCurtainHandle(atX x: CGFloat, in ctx: CGContext) {
        let alignedX = floor(x) + 0.5
        ctx.saveGState()

        // High-contrast double-stroke divider (zero CPU Gaussian blur)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        ctx.setLineWidth(3.6)
        ctx.move(to: CGPoint(x: alignedX, y: 0))
        ctx.addLine(to: CGPoint(x: alignedX, y: bounds.height))
        ctx.strokePath()

        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.94).cgColor)
        ctx.setLineWidth(1.6)
        ctx.move(to: CGPoint(x: alignedX, y: 0))
        ctx.addLine(to: CGPoint(x: alignedX, y: bounds.height))
        ctx.strokePath()

        let knobRadius: CGFloat = 17
        let knobRect = CGRect(
            x: alignedX - knobRadius,
            y: bounds.midY - knobRadius,
            width: knobRadius * 2,
            height: knobRadius * 2
        )
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.setLineWidth(3.6)
        ctx.strokeEllipse(in: knobRect)

        ctx.setFillColor(NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.14, alpha: 0.94).cgColor)
        ctx.fillEllipse(in: knobRect)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.88).cgColor)
        ctx.setLineWidth(1.6)
        ctx.strokeEllipse(in: knobRect)
        ctx.restoreGState()

        if let sym = NSImage(
            systemSymbolName: "chevron.left.chevron.right",
            accessibilityDescription: L10n.shared.t("compare.mode.splitCurtain")
        )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .bold)) {
            let tinted = CanvasDrawingHelpers.tintedImage(sym, color: .white)
            let s = tinted.size
            tinted.draw(in: CGRect(x: alignedX - s.width * 0.5, y: bounds.midY - s.height * 0.5, width: s.width, height: s.height))
        }
    }

    // MARK: - Gestures (Magic Trackpad + External Mouse)

    public override func scrollWheel(with event: NSEvent) {
        let preset = store?.settings.gesturePreset ?? .macNative
        let invert = store?.settings.invertZoom ?? false
        let isTrackpad = event.hasPreciseScrollingDeltas
        let cursor = convert(event.locationInWindow, from: nil)

        switch preset {
        case .macNative, .modeAdaptive:
            if isTrackpad {
                if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
                    let sign: CGFloat = invert ? -1.0 : 1.0
                    applyZoom(factor: exp(event.scrollingDeltaY * 0.008 * sign), at: cursor)
                } else {
                    applyPan(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, at: cursor)
                }
            } else {
                let raw = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY * 10.0
                let clamped = min(max(raw, -40), 40)
                let sign: CGFloat = invert ? -1.0 : 1.0
                applyZoom(factor: exp(clamped * 0.025 * sign), at: cursor)
            }

        case .classicWheel:
            if event.modifierFlags.contains(.shift) {
                applyPan(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, at: cursor)
            } else {
                let raw = isTrackpad
                    ? event.scrollingDeltaY * 0.45
                    : (event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY * 10.0)
                let clamped = min(max(raw, -40), 40)
                let sign: CGFloat = invert ? -1.0 : 1.0
                applyZoom(factor: exp(clamped * 0.02 * sign), at: cursor)
            }
        }
    }

    public override func magnify(with event: NSEvent) {
        let invert = store?.settings.invertZoom ?? false
        let sign: CGFloat = invert ? -1.0 : 1.0
        let cursor = convert(event.locationInWindow, from: nil)
        if event.phase == .began || !isPinchingCompare {
            isPinchingCompare = true
            rawPinchZoomLeft = leftCamera.zoomMultiplier
            rawPinchZoomRight = rightCamera.zoomMultiplier
            cancelCameraAnimation()
        }
        applyZoom(factor: exp(event.magnification * sign), at: cursor, allowRubberBand: true)
        if event.phase == .ended || event.phase == .cancelled {
            isPinchingCompare = false
            bounceBackCompareIfNeeded()
            syncZoomPercentToStore(force: true)
        }
    }

    // MARK: - Mouse Events

    public override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt
        if store?.isColorPickerActive == true {
            sampleColor(at: pt)
            needsDisplay = true
        }
        updateCursor()
    }

    public override func mouseExited(with event: NSEvent) {
        hoverPoint = nil
        NSCursor.arrow.set()
        if store?.isColorPickerActive == true {
            needsDisplay = true
        }
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt

        if store?.isColorPickerActive == true {
            sampleColor(at: pt)
            needsDisplay = true
            return
        }

        if layoutMode == .splitCurtain && abs(pt.x - curtainX()) <= curtainHitHalfWidth && !isSpacePressed {
            dragMode = .curtain
            updateCursor()
            return
        }

        if event.clickCount >= 2 {
            if event.clickCount % 2 == 0 {
                toggle100PercentOrFit(at: pt)
            }
            return
        }

        if isPointInLeftPane(pt) || isSynced {
            dragMode = .panLeft(startPoint: pt, lastPoint: pt, didMove: false)
        } else {
            dragMode = .panRight(startPoint: pt, lastPoint: pt, didMove: false)
        }
        updateCursor()
    }

    public override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt

        if store?.isColorPickerActive == true {
            sampleColor(at: pt)
            needsDisplay = true
            return
        }

        switch dragMode {
        case .none:
            break
        case .curtain:
            cancelCameraAnimation()
            let nextFraction = min(max(pt.x / max(bounds.width, 1), 0.03), 0.97)
            curtainFraction = nextFraction
            syncCurtainToStore(force: false)
            needsDisplay = true
        case .panLeft(let startPt, let last, let didMove):
            if !didMove {
                guard hypot(pt.x - startPt.x, pt.y - startPt.y) >= dragHysteresisPt else { return }
                applyPan(dx: pt.x - startPt.x, dy: pt.y - startPt.y, at: leftPaneRect().origin)
                dragMode = .panLeft(startPoint: startPt, lastPoint: pt, didMove: true)
                updateCursor()
                return
            }
            applyPan(dx: pt.x - last.x, dy: pt.y - last.y, at: leftPaneRect().origin)
            dragMode = .panLeft(startPoint: startPt, lastPoint: pt, didMove: true)
        case .panRight(let startPt, let last, let didMove):
            if !didMove {
                guard hypot(pt.x - startPt.x, pt.y - startPt.y) >= dragHysteresisPt else { return }
                applyPan(dx: pt.x - startPt.x, dy: pt.y - startPt.y, at: CGPoint(x: rightPaneRect().midX, y: rightPaneRect().midY))
                dragMode = .panRight(startPoint: startPt, lastPoint: pt, didMove: true)
                updateCursor()
                return
            }
            applyPan(dx: pt.x - last.x, dy: pt.y - last.y, at: CGPoint(x: rightPaneRect().midX, y: rightPaneRect().midY))
            dragMode = .panRight(startPoint: startPt, lastPoint: pt, didMove: true)
        }
    }

    public override func mouseUp(with event: NSEvent) {
        if case .curtain = dragMode {
            syncCurtainToStore(force: true)
        }
        dragMode = .none
        updateCursor()
    }

    public override func otherMouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        dragMode = (isPointInLeftPane(pt) || isSynced)
            ? .panLeft(startPoint: pt, lastPoint: pt, didMove: true)
            : .panRight(startPoint: pt, lastPoint: pt, didMove: true)
        updateCursor()
    }

    public override func otherMouseDragged(with event: NSEvent) {
        mouseDragged(with: event)
    }

    public override func otherMouseUp(with event: NSEvent) {
        dragMode = .none
        updateCursor()
    }

    // MARK: - Responder Copy & Keyboard (Zero System Beeps)

    @objc public func copy(_ sender: Any?) {
        let targetItem = store?.compareLeftItem ?? store?.compareRightItem
        let pb = NSPasteboard.general
        if let url = targetItem?.source.fileURL {
            pb.clearContents()
            pb.writeObjects([url as NSURL])
        } else if let cg = leftCGImage ?? rightCGImage {
            pb.clearContents()
            let nsImg = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            pb.writeObjects([nsImg])
        }
    }

    public override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if event.keyCode == 49 {
            isSpacePressed = true
            updateCursor()
            return
        }
        if event.keyCode == 53, store?.isColorPickerActive == true {
            store?.toggleColorPicker()
            return
        }
        if let action = ShortcutManager.shared.matchAction(
            for: event,
            allowedActions: [.toggleGrayscale, .toggleColorPicker]
        ) {
            switch action {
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
        if let chars = event.charactersIgnoringModifiers?.lowercased(), mods.isEmpty {
            switch chars {
            case "f", "0":
                resetView()
                return
            default:
                break
            }
        }

        // Never fall through non-command/non-control keys into super.keyDown (prevents NSBeep)
        if mods.intersection([.command, .control]).isEmpty {
            return
        }
        super.keyDown(with: event)
    }

    public override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            isSpacePressed = false
            updateCursor()
            return
        }
        super.keyUp(with: event)
    }

    // MARK: - Cursor

    private func updateCursor() {
        if store?.isColorPickerActive == true {
            NSCursor.crosshair.set()
            return
        }
        if case .curtain = dragMode {
            NSCursor.resizeLeftRight.set()
            return
        }
        if case .panLeft = dragMode {
            NSCursor.closedHand.set()
            return
        }
        if case .panRight = dragMode {
            NSCursor.closedHand.set()
            return
        }
        if layoutMode == .splitCurtain, let pt = hoverPoint, abs(pt.x - curtainX()) <= curtainHitHalfWidth {
            NSCursor.resizeLeftRight.set()
            return
        }
        if isSpacePressed {
            NSCursor.openHand.set()
            return
        }
        NSCursor.arrow.set()
    }
}
