import AppKit
import CoreGraphics
import Foundation

/// Native AppKit single-image viewer for Browser mode and Lightbox Preview Mode.
/// - Fit-to-window by default (`2pt` edge-to-edge inset in Lightbox Preview Mode, `18pt` in Studio split)
/// - Native `NSDraggingSource` when fitted: drag single or multi-selected image directly to Canvas Drop Dock / Canvas tab / Canvas view / Finder
/// - Pinch-to-zoom anchored to cursor; on-demand full-res decode when zoomed in
/// - Smooth 200ms cubic ease-out double-click 100% <-> Fit & 90° rotation animations (gated by `animationsEnabled`)
/// - Two-finger scroll pans smoothly when zoomed; when fitted, horizontal two-finger swipe flips prev/next
/// - Two-finger temporary preview rotate with ±3° 90° magnetic snap
/// - Decoupled `LiveHUDState.previewZoomPercent` updates (<= 10Hz) & ~5Hz pointer activity wake callback
/// - Zero system beeps; grayscale & live eyedropper; 0% CPU sleep when `isActive == false`
@MainActor
public final class SingleImageNSView: NSView, NSDraggingSource {
    private struct ViewTransformAnimation {
        let startZoom: CGFloat
        let targetZoom: CGFloat
        let startPan: CGPoint
        let targetPan: CGPoint
        let startRotation: Double
        let targetRotation: Double
        let startTime: CFTimeInterval
        let duration: CFTimeInterval
    }

    // MARK: - Public Lightbox Configuration

    public weak var store: AppStore?
    public var isPreviewLightbox: Bool = false {
        didSet {
            if oldValue != isPreviewLightbox && isViewActive {
                needsDisplay = true
                syncPreviewZoomPercent(deferToNextRunLoop: true, force: true)
            }
        }
    }
    public var onPointerActivity: (() -> Void)?

    // MARK: - State

    private var isViewActive: Bool = true
    private var currentItem: MediaItem?
    private var currentItemID: String?
    private var cgImage: CGImage?
    private var isFullResLoaded: Bool = false
    private var grayCGImage: CGImage?
    private var grayIsFullRes: Bool = false
    private var grayInFlightKey: String?
    private var loadTask: Task<Void, Never>?
    private var fullResUpgradeTask: Task<Void, Never>?

    /// Multiplier relative to Fit-to-window scale (`1.0` = Fit).
    private var zoomMultiplier: CGFloat = 1.0
    /// Pan offset in view points from viewport center.
    private var pan: CGPoint = .zero
    /// Temporary preview rotation in degrees clockwise (resets on next/prev image or Fit reset).
    private var previewRotationDegrees: Double = 0.0
    private var rawPreviewRotationDegrees: Double = 0.0
    private var lastRotateSnappedCardinal: Int?
    private var isRotatingPreview: Bool = false
    private var activeRotateHUDDegrees: Double?
    private var activeRotateHUDIsSnapped: Bool = false

    // Preview trigger tracking (only fires on increment after initial attach)
    private var hasInitializedPreviewTriggers: Bool = false
    private var lastPreviewToggle100Trigger: Int = 0
    private var lastPreviewResetFitTrigger: Int = 0
    private var lastPreviewRotateCWTrigger: Int = 0
    private var lastPreviewRotateCCWTrigger: Int = 0
    private var lastPreviewZoomSyncTime: CFTimeInterval = 0
    private var lastPointerActivityReportTime: CFTimeInterval = 0

    // Pan & Drag-out source state
    private var isPanning: Bool = false
    private var panStartPoint: CGPoint = .zero
    private var panDidExceedThreshold: Bool = false
    private var lastDragPoint: CGPoint = .zero
    private var dragOutStartEvent: NSEvent?
    private var dragOutStartPoint: CGPoint = .zero
    private var didStartDragSession: Bool = false

    // Dirty-check cache (avoid unconditional redraws on unrelated AppStore publishes)
    private var lastSyncedGrayscale: Bool?
    private var lastSyncedColorPicker: Bool?
    private var lastSyncedPickedColor: PickedColor?
    private var lastSyncedAppearance: AppAppearance?

    // Non-blocking loading spinner & smooth 200ms transform animation
    private var spinnerTimer: Timer?
    private var spinnerPhase: CGFloat = 0
    private var transformAnimation: ViewTransformAnimation?
    private var transformAnimationTimer: Timer?

    private var hoverPoint: CGPoint?
    private var trackingAreaRef: NSTrackingArea?
    private var languageObserver: NSObjectProtocol?

    // Horizontal two-finger swipe navigation accumulator (only active when at Fit zoom)
    private var swipeAccumX: CGFloat = 0
    private var swipeAccumY: CGFloat = 0
    private var swipeConsumedInGesture: Bool = false

    private let minZoomMult: CGFloat = 0.5
    private let maxZoomMult: CGFloat = 32.0
    private let dragHysteresisPt: CGFloat = 4.0
    private let transformAnimationDuration: CFTimeInterval = 0.20
    private static let mediaIDsPasteboardPrefix = "loopview-media-ids:"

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
        loadTask?.cancel()
        fullResUpgradeTask?.cancel()
        spinnerTimer?.invalidate()
        transformAnimationTimer?.invalidate()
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
            cancelTransformAnimation()
            isPanning = false
            panDidExceedThreshold = false
            dragOutStartEvent = nil
            didStartDragSession = false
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
            if isPreviewLightbox {
                syncPreviewZoomPercent(deferToNextRunLoop: true, force: true)
            }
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
            if isPreviewLightbox {
                syncPreviewZoomPercent(deferToNextRunLoop: true, force: true)
            }
        } else {
            stopSpinner()
            cancelTransformAnimation()
        }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if isPreviewLightbox && isViewActive && newSize.width > 20 && newSize.height > 20 {
            syncPreviewZoomPercent(deferToNextRunLoop: true, force: false)
        }
    }

    // MARK: - Pointer Activity & Decoupled Zoom Reporting

    private func reportPointerActivity(force: Bool = false) {
        guard let callback = onPointerActivity else { return }
        let now = CACurrentMediaTime()
        if force || (now - lastPointerActivityReportTime) >= 0.20 {
            lastPointerActivityReportTime = now
            callback()
        }
    }

    private func currentZoomPercentForHUD() -> Int {
        guard let img = cgImage, bounds.width > 20, bounds.height > 20 else {
            return max(Int((zoomMultiplier * 100.0).rounded()), 1)
        }
        let backingScale = window?.backingScaleFactor ?? 2.0
        let actualScale = fitScale(for: img) * zoomMultiplier * backingScale
        return max(Int((actualScale * 100.0).rounded()), 1)
    }

    private func syncPreviewZoomPercent(deferToNextRunLoop: Bool = false, force: Bool = false) {
        guard isPreviewLightbox, let store else { return }
        let now = CACurrentMediaTime()
        if !force && (now - lastPreviewZoomSyncTime) < 0.10 {
            return
        }
        let pct = currentZoomPercentForHUD()
        guard store.hudState.previewZoomPercent != pct else { return }
        lastPreviewZoomSyncTime = now
        if deferToNextRunLoop {
            DispatchQueue.main.async { [weak store] in
                if let store, store.hudState.previewZoomPercent != pct {
                    store.hudState.previewZoomPercent = pct
                }
            }
        } else {
            store.hudState.previewZoomPercent = pct
        }
    }

    // MARK: - Loading Spinner Lifecycle

    private var needsLoadingSpinner: Bool {
        isViewActive && currentItemID != nil && cgImage == nil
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

    // MARK: - Sync from AppStore (Strict Dirty Check + Preview Triggers)

    public func syncFromStore(_ store: AppStore, item: MediaItem?) {
        self.store = store
        var dirty = false

        if !hasInitializedPreviewTriggers {
            hasInitializedPreviewTriggers = true
            lastPreviewToggle100Trigger = store.previewToggle100Trigger
            lastPreviewResetFitTrigger = store.previewResetFitTrigger
            lastPreviewRotateCWTrigger = store.previewRotateCWTrigger
            lastPreviewRotateCCWTrigger = store.previewRotateCCWTrigger
        }

        if item?.id != currentItemID {
            cancelTransformAnimation()
            currentItem = item
            currentItemID = item?.id
            zoomMultiplier = 1.0
            pan = .zero
            previewRotationDegrees = 0.0
            rawPreviewRotationDegrees = 0.0
            lastRotateSnappedCardinal = nil
            isRotatingPreview = false
            activeRotateHUDDegrees = nil
            activeRotateHUDIsSnapped = false
            loadImage(for: item)
            syncPreviewZoomPercent(deferToNextRunLoop: true, force: true)
            dirty = true
        } else {
            currentItem = item
        }

        // Handle Lightbox Preview HUD action triggers (only fire on increment)
        if isPreviewLightbox {
            if store.previewToggle100Trigger != lastPreviewToggle100Trigger {
                lastPreviewToggle100Trigger = store.previewToggle100Trigger
                toggle100PercentOrFit(at: CGPoint(x: bounds.midX, y: bounds.midY), deferZoomSync: true)
                dirty = true
            }
            if store.previewResetFitTrigger != lastPreviewResetFitTrigger {
                lastPreviewResetFitTrigger = store.previewResetFitTrigger
                resetToFit(animated: true, deferZoomSync: true)
                dirty = true
            }
            if store.previewRotateCWTrigger != lastPreviewRotateCWTrigger {
                lastPreviewRotateCWTrigger = store.previewRotateCWTrigger
                rotateBy90(clockwise: true, deferZoomSync: true)
                dirty = true
            }
            if store.previewRotateCCWTrigger != lastPreviewRotateCCWTrigger {
                lastPreviewRotateCCWTrigger = store.previewRotateCCWTrigger
                rotateBy90(clockwise: false, deferZoomSync: true)
                dirty = true
            }
        } else {
            // Keep trigger cursors synced when not in lightbox so later entry never replays stale triggers
            lastPreviewToggle100Trigger = store.previewToggle100Trigger
            lastPreviewResetFitTrigger = store.previewResetFitTrigger
            lastPreviewRotateCWTrigger = store.previewRotateCWTrigger
            lastPreviewRotateCCWTrigger = store.previewRotateCCWTrigger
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
            ensureGrayscaleCache()
        }

        updateSpinnerState()
        if dirty {
            updateCursor()
            needsDisplay = true
        }
    }

    private func loadImage(for item: MediaItem?) {
        loadTask?.cancel()
        fullResUpgradeTask?.cancel()
        cgImage = nil
        isFullResLoaded = false
        grayCGImage = nil
        grayIsFullRes = false
        grayInFlightKey = nil

        guard let item else {
            updateSpinnerState()
            needsDisplay = true
            return
        }

        let loader = store?.imageLoader ?? ImageLoaderService.shared
        let source = item.source
        let targetID = item.id
        let needGray = store?.isGrayscalePreview ?? false

        loadTask = Task { [weak self] in
            if let quick = await loader.loadCGImage(for: source, maxPixelSize: 1280) {
                guard !Task.isCancelled else { return }
                let quickGray: CGImage? = needGray
                    ? await Task.detached(priority: .userInitiated) { loader.makeGrayscaleImage(from: quick) }.value
                    : nil
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.currentItemID == targetID, self.cgImage == nil else { return }
                    self.cgImage = quick
                    if let quickGray, !self.grayIsFullRes {
                        self.grayCGImage = quickGray
                    }
                    self.updateSpinnerState()
                    self.syncPreviewZoomPercent(force: true)
                    self.needsDisplay = true
                }
            }

            guard let screenFit = await loader.loadCGImage(for: source, maxPixelSize: 2048) else { return }
            guard !Task.isCancelled else { return }
            let screenGray: CGImage? = needGray
                ? await Task.detached(priority: .userInitiated) { loader.makeGrayscaleImage(from: screenFit) }.value
                : nil
            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self, self.currentItemID == targetID, !self.isFullResLoaded else { return }
                self.cgImage = screenFit
                if let screenGray, !self.grayIsFullRes {
                    self.grayCGImage = screenGray
                }
                self.updateSpinnerState()
                self.syncPreviewZoomPercent(force: true)
                self.needsDisplay = true
                if self.zoomMultiplier > 1.35 {
                    self.upgradeToFullResolutionIfNeeded()
                }
            }
        }
        updateSpinnerState()
    }

    private func upgradeToFullResolutionIfNeeded() {
        guard !isFullResLoaded,
              let item = currentItem,
              fullResUpgradeTask == nil else { return }

        let loader = store?.imageLoader ?? ImageLoaderService.shared
        let source = item.source
        let targetID = item.id
        let needGray = store?.isGrayscalePreview ?? false

        fullResUpgradeTask = Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.fullResUpgradeTask = nil
                }
            }
            guard let full = await loader.loadCGImage(for: source, maxPixelSize: nil) else { return }
            guard !Task.isCancelled else { return }
            let fullGray: CGImage? = needGray
                ? await Task.detached(priority: .userInitiated) { loader.makeGrayscaleImage(from: full) }.value
                : nil
            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self, self.currentItemID == targetID else { return }
                self.cgImage = full
                self.isFullResLoaded = true
                if let fullGray {
                    self.grayCGImage = fullGray
                    self.grayIsFullRes = true
                }
                self.syncPreviewZoomPercent(force: true)
                self.needsDisplay = true
            }
        }
    }

    private func ensureGrayscaleCache() {
        guard let src = cgImage, let targetID = currentItemID else { return }
        let wantFull = isFullResLoaded
        if grayCGImage != nil && (grayIsFullRes || !wantFull) { return }
        let key = "\(targetID)#\(wantFull)"
        guard grayInFlightKey != key else { return }
        grayInFlightKey = key

        let loader = store?.imageLoader ?? ImageLoaderService.shared
        Task.detached(priority: .userInitiated) {
            let gray = loader.makeGrayscaleImage(from: src)
            await MainActor.run { [weak self] in
                guard let self else { return }
                if self.grayInFlightKey == key {
                    self.grayInFlightKey = nil
                }
                guard self.currentItemID == targetID else { return }
                if self.grayIsFullRes && !wantFull { return }
                self.grayCGImage = gray
                if wantFull { self.grayIsFullRes = true }
                self.needsDisplay = true
            }
        }
    }

    // MARK: - Geometry & Camera

    private var isFitted: Bool {
        zoomMultiplier <= 1.02
    }

    private func fitScale(for image: CGImage, rotationDegrees: Double? = nil) -> CGFloat {
        let inset: CGFloat = isPreviewLightbox ? 2.0 : 18.0
        let availW = max(bounds.width - inset * 2, 20)
        let availH = max(bounds.height - inset * 2, 20)
        let imgW = max(CGFloat(image.width), 1)
        let imgH = max(CGFloat(image.height), 1)

        let deg = rotationDegrees ?? previewRotationDegrees
        if abs(deg.truncatingRemainder(dividingBy: 180.0)) > 0.01 {
            let rad = deg * .pi / 180.0
            let cosA = CGFloat(abs(cos(rad)))
            let sinA = CGFloat(abs(sin(rad)))
            let rotW = max(imgW * cosA + imgH * sinA, 1)
            let rotH = max(imgW * sinA + imgH * cosA, 1)
            return min(availW / rotW, availH / rotH)
        }
        return min(availW / imgW, availH / imgH)
    }

    private func imageDrawRect(for image: CGImage) -> CGRect {
        let scale = fitScale(for: image) * zoomMultiplier
        let w = CGFloat(image.width) * scale
        let h = CGFloat(image.height) * scale
        let cx = bounds.midX + pan.x
        let cy = bounds.midY + pan.y
        return CGRect(x: cx - w * 0.5, y: cy - h * 0.5, width: w, height: h)
    }

    // MARK: - Smooth 200ms Cursor-Anchored Zoom & Rotation Animation

    private func cancelTransformAnimation() {
        transformAnimation = nil
        transformAnimationTimer?.invalidate()
        transformAnimationTimer = nil
    }

    private func animateTransform(
        toZoom targetZoom: CGFloat,
        toPan targetPan: CGPoint,
        toRotation targetRotation: Double,
        animated: Bool,
        deferZoomSync: Bool = false
    ) {
        let shouldAnimate = animated && (store?.animationsEnabled ?? true) && bounds.width > 20 && bounds.height > 20
        guard shouldAnimate else {
            cancelTransformAnimation()
            zoomMultiplier = targetZoom
            pan = targetPan
            previewRotationDegrees = CanvasDrawingHelpers.normalizedAngle360(targetRotation)
            rawPreviewRotationDegrees = previewRotationDegrees
            if targetZoom > 1.35 {
                upgradeToFullResolutionIfNeeded()
            }
            syncPreviewZoomPercent(deferToNextRunLoop: deferZoomSync, force: true)
            needsDisplay = true
            return
        }

        if targetZoom > 1.35 {
            upgradeToFullResolutionIfNeeded()
        }

        transformAnimation = ViewTransformAnimation(
            startZoom: max(zoomMultiplier, 0.01),
            targetZoom: max(targetZoom, 0.01),
            startPan: pan,
            targetPan: targetPan,
            startRotation: previewRotationDegrees,
            targetRotation: targetRotation,
            startTime: CACurrentMediaTime(),
            duration: transformAnimationDuration
        )
        if transformAnimationTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.stepTransformAnimation()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            transformAnimationTimer = timer
        }
    }

    private func stepTransformAnimation() {
        guard let anim = transformAnimation else {
            cancelTransformAnimation()
            return
        }
        let rawT = (CACurrentMediaTime() - anim.startTime) / max(anim.duration, 0.001)
        if rawT >= 1.0 {
            zoomMultiplier = anim.targetZoom
            pan = anim.targetPan
            previewRotationDegrees = CanvasDrawingHelpers.normalizedAngle360(anim.targetRotation)
            rawPreviewRotationDegrees = previewRotationDegrees
            cancelTransformAnimation()
            syncPreviewZoomPercent(force: true)
            needsDisplay = true
            return
        }
        let t = min(max(rawT, 0.0), 1.0)
        let u = CGFloat(1.0 - pow(1.0 - t, 3.0))

        let logStart = log(Double(anim.startZoom))
        let logTarget = log(Double(anim.targetZoom))
        let currZoom = CGFloat(exp(logStart * (1.0 - Double(u)) + logTarget * Double(u)))

        let startRelX = anim.startPan.x / anim.startZoom
        let startRelY = anim.startPan.y / anim.startZoom
        let targetRelX = anim.targetPan.x / anim.targetZoom
        let targetRelY = anim.targetPan.y / anim.targetZoom

        zoomMultiplier = currZoom
        pan = CGPoint(
            x: (startRelX + (targetRelX - startRelX) * u) * currZoom,
            y: (startRelY + (targetRelY - startRelY) * u) * currZoom
        )
        previewRotationDegrees = anim.startRotation + (anim.targetRotation - anim.startRotation) * Double(u)
        syncPreviewZoomPercent(force: false)
        needsDisplay = true
    }

    private func clampedPan(_ candidate: CGPoint, forZoom targetZoom: CGFloat) -> CGPoint {
        guard let image = cgImage else { return candidate }
        let scale = fitScale(for: image) * targetZoom
        let drawnW = CGFloat(image.width) * scale
        let drawnH = CGFloat(image.height) * scale
        let maxOffsetX = max((drawnW - bounds.width) * 0.5 + 48, 0)
        let maxOffsetY = max((drawnH - bounds.height) * 0.5 + 48, 0)
        return CGPoint(
            x: min(max(candidate.x, -maxOffsetX), maxOffsetX),
            y: min(max(candidate.y, -maxOffsetY), maxOffsetY)
        )
    }

    private func resetToFit(animated: Bool = true, deferZoomSync: Bool = false) {
        lastRotateSnappedCardinal = nil
        isRotatingPreview = false
        activeRotateHUDDegrees = nil
        activeRotateHUDIsSnapped = false
        let currentRot = transformAnimation?.targetRotation ?? previewRotationDegrees
        let shortestToZero = currentRot + CanvasDrawingHelpers.shortestAngleDelta(from: currentRot, to: 0.0)
        animateTransform(
            toZoom: 1.0,
            toPan: .zero,
            toRotation: shortestToZero,
            animated: animated,
            deferZoomSync: deferZoomSync
        )
    }

    private func rotateBy90(clockwise: Bool, deferZoomSync: Bool = false) {
        let baseRot = transformAnimation?.targetRotation ?? previewRotationDegrees
        let baseZoom = transformAnimation?.targetZoom ?? zoomMultiplier
        let basePan = transformAnimation?.targetPan ?? pan
        let snappedBase = (baseRot / 90.0).rounded() * 90.0
        let targetRot = snappedBase + (clockwise ? 90.0 : -90.0)
        SoundEffectService.shared.play(.snap)
        animateTransform(
            toZoom: baseZoom,
            toPan: basePan,
            toRotation: targetRot,
            animated: true,
            deferZoomSync: deferZoomSync
        )
    }

    private func applyZoom(factor: CGFloat, at viewPoint: CGPoint) {
        guard factor.isFinite, factor > 0 else { return }
        cancelTransformAnimation()
        let oldZoom = zoomMultiplier
        let newZoom = min(max(oldZoom * factor, minZoomMult), maxZoomMult)
        let ratio = newZoom / max(oldZoom, 0.0001)

        let relX = viewPoint.x - bounds.midX
        let relY = viewPoint.y - bounds.midY
        pan.x = relX - (relX - pan.x) * ratio
        pan.y = relY - (relY - pan.y) * ratio
        zoomMultiplier = newZoom

        if newZoom > 1.35 {
            upgradeToFullResolutionIfNeeded()
        }

        if newZoom <= 1.02 {
            if newZoom < 1.0 {
                pan = .zero
            } else {
                pan.x *= 0.85
                pan.y *= 0.85
            }
        } else {
            clampPan()
        }
        syncPreviewZoomPercent(force: false)
        needsDisplay = true
    }

    private func clampPan() {
        pan = clampedPan(pan, forZoom: zoomMultiplier)
    }

    // MARK: - Smart Double-Click Routing (v1.9.0)

    public enum DoubleClickPreviewAction: Equatable, Sendable {
        case resetToFit
        case enterQuickPreview
        case expandWorkspace
    }

    /// Pure decision helper:
    /// - If zoomed in (`!isFitted`), double-click smoothly resets back to Fit.
    /// - Otherwise, in Browser split preview -> enters Quick Preview; in Quick Preview -> expands full Workspace.
    public nonisolated static func resolveDoubleClickAction(
        isPreviewLightbox: Bool,
        isZoomedIn: Bool
    ) -> DoubleClickPreviewAction {
        if isZoomedIn {
            return .resetToFit
        }
        return isPreviewLightbox ? .expandWorkspace : .enterQuickPreview
    }

    private func handleSmartDoubleClick(at viewPoint: CGPoint) {
        let action = Self.resolveDoubleClickAction(
            isPreviewLightbox: isPreviewLightbox,
            isZoomedIn: !isFitted
        )
        switch action {
        case .resetToFit:
            animateTransform(toZoom: 1.0, toPan: .zero, toRotation: 0.0, animated: true)
        case .enterQuickPreview:
            if let store, let item = currentItem ?? store.activeItem {
                store.enterPreviewMode(for: item, origin: .browserGrid)
            } else {
                toggle100PercentOrFit(at: viewPoint)
            }
        case .expandWorkspace:
            store?.expandPreviewToWorkspace()
        }
    }

    private func toggle100PercentOrFit(at viewPoint: CGPoint, deferZoomSync: Bool = false) {
        let effectiveZoom = transformAnimation?.targetZoom ?? zoomMultiplier
        let currentRot = transformAnimation?.targetRotation ?? previewRotationDegrees
        if effectiveZoom > 1.02 {
            animateTransform(
                toZoom: 1.0,
                toPan: .zero,
                toRotation: currentRot,
                animated: true,
                deferZoomSync: deferZoomSync
            )
            return
        }
        guard let image = cgImage else { return }
        let backingScale = window?.backingScaleFactor ?? 2.0
        let fitS = fitScale(for: image)
        let actualPixelScale = 1.0 / max(backingScale, 1.0)
        let actualPixelMult = actualPixelScale / max(fitS, 0.001)
        // Hit exact 100% actual pixels when image is downscaled to fit; otherwise zoom 2.0x for small images
        let desiredZoom = actualPixelMult > 1.05 ? actualPixelMult : 2.0
        let targetZoom = min(max(desiredZoom, 1.05), maxZoomMult)

        let ratio = targetZoom / max(zoomMultiplier, 0.001)
        let relX = viewPoint.x - bounds.midX
        let relY = viewPoint.y - bounds.midY
        let rawTargetPan = CGPoint(
            x: relX - (relX - pan.x) * ratio,
            y: relY - (relY - pan.y) * ratio
        )
        let finalPan = clampedPan(rawTargetPan, forZoom: targetZoom)
        animateTransform(
            toZoom: targetZoom,
            toPan: finalPan,
            toRotation: currentRot,
            animated: true,
            deferZoomSync: deferZoomSync
        )
    }

    // MARK: - Eyedropper Sampling

    private func sampleColor(at viewPoint: CGPoint) {
        guard let store, store.isColorPickerActive, let cg = cgImage else { return }
        let drawRect = imageDrawRect(for: cg)
        guard drawRect.width > 0, drawRect.height > 0 else { return }

        let dx = viewPoint.x - drawRect.midX
        let dy = viewPoint.y - drawRect.midY
        let rad = CGFloat(-previewRotationDegrees * .pi / 180.0)
        let cosA = cos(rad)
        let sinA = sin(rad)
        let localX = dx * cosA - dy * sinA
        let localY = dx * sinA + dy * cosA
        guard abs(localX) <= drawRect.width * 0.5, abs(localY) <= drawRect.height * 0.5 else { return }

        let normPt = CGPoint(
            x: (localX + drawRect.width * 0.5) / drawRect.width,
            y: (localY + drawRect.height * 0.5) / drawRect.height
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

        let grayscale = store?.isGrayscalePreview ?? false
        let renderImg = grayscale ? (grayCGImage ?? cgImage) : cgImage

        if let renderImg {
            let drawRect = imageDrawRect(for: renderImg)
            let quality: CGInterpolationQuality = zoomMultiplier >= 3.5 ? .none : .medium

            if !isPreviewLightbox {
                CanvasDrawingHelpers.drawStudioFrameBackdrop(
                    in: drawRect,
                    context: ctx,
                    isDark: isDark,
                    rotationDegrees: previewRotationDegrees
                )
            }

            CanvasDrawingHelpers.drawFlippedCGImage(
                renderImg,
                in: drawRect,
                context: ctx,
                rotationDegrees: previewRotationDegrees,
                interpolation: quality
            )

            if let deg = activeRotateHUDDegrees {
                let badge = CanvasDrawingHelpers.formatRotationBadge(deg, isSnapped: activeRotateHUDIsSnapped)
                let accent = activeRotateHUDIsSnapped
                    ? NSColor(calibratedRed: 0.25, green: 0.85, blue: 0.98, alpha: 1.0)
                    : NSColor.controlAccentColor
                let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
                let badgeW = (badge as NSString).size(withAttributes: [.font: font]).width + 34
                CanvasDrawingHelpers.drawStudioBadge(
                    text: badge,
                    at: CGPoint(x: max((bounds.width - badgeW) * 0.5, 16), y: isPreviewLightbox ? 64 : 16),
                    accentColor: accent,
                    isDark: isDark
                )
            }

            // In split studio mode show corner zoom pill; Lightbox mode displays live PreviewZoomBadge in top glass pill
            if !isFitted && !isPreviewLightbox {
                let label = "\(currentZoomPercentForHUD())%"
                CanvasDrawingHelpers.drawStudioBadge(
                    text: label,
                    at: CGPoint(x: bounds.maxX - 74, y: bounds.maxY - 36),
                    accentColor: nil,
                    isDark: isDark
                )
            }
        } else if currentItemID != nil {
            CanvasDrawingHelpers.drawLoadingSpinner(in: bounds, phase: spinnerPhase, isDark: isDark)
        } else {
            CanvasDrawingHelpers.drawEmptyState(
                in: bounds,
                symbolName: "photo",
                title: L10n.shared.t("browser.preview.selectHint"),
                subtitle: nil,
                isDark: isDark
            )
        }

        if store?.isColorPickerActive == true, let cursor = hoverPoint {
            CanvasDrawingHelpers.drawEyedropperHUD(
                at: cursor,
                in: bounds,
                pickedColor: store?.pickedColor
            )
        }
    }

    // MARK: - Magic Trackpad & Mouse Gestures

    public override func scrollWheel(with event: NSEvent) {
        reportPointerActivity()
        let preset = store?.settings.gesturePreset ?? .macNative
        let invert = store?.settings.invertZoom ?? false
        let isTrackpad = event.hasPreciseScrollingDeltas
        let cursor = convert(event.locationInWindow, from: nil)

        if isTrackpad {
            if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
                let sign: CGFloat = invert ? -1.0 : 1.0
                applyZoom(factor: exp(event.scrollingDeltaY * 0.008 * sign), at: cursor)
                if event.phase == .ended || event.momentumPhase == .ended {
                    syncPreviewZoomPercent(force: true)
                }
                return
            }

            if preset == .classicWheel && !event.modifierFlags.contains(.shift) {
                let sign: CGFloat = invert ? -1.0 : 1.0
                let clamped = min(max(event.scrollingDeltaY * 0.45, -40), 40)
                applyZoom(factor: exp(clamped * 0.02 * sign), at: cursor)
                if event.phase == .ended || event.momentumPhase == .ended {
                    syncPreviewZoomPercent(force: true)
                }
                return
            }

            if isFitted {
                if event.phase == .began {
                    swipeAccumX = 0
                    swipeAccumY = 0
                    swipeConsumedInGesture = false
                }
                if event.momentumPhase.isEmpty {
                    swipeAccumX += event.scrollingDeltaX
                    swipeAccumY += event.scrollingDeltaY

                    if !swipeConsumedInGesture,
                       abs(swipeAccumX) > 46,
                       abs(swipeAccumX) > abs(swipeAccumY) * 1.3 {
                        swipeConsumedInGesture = true
                        if swipeAccumX < 0 {
                            store?.selectNextItem()
                        } else {
                            store?.selectPreviousItem()
                        }
                    }
                }
                if event.phase == .ended || event.phase == .cancelled {
                    swipeAccumX = 0
                    swipeAccumY = 0
                    swipeConsumedInGesture = false
                }
            } else {
                cancelTransformAnimation()
                pan.x += event.scrollingDeltaX
                pan.y += event.scrollingDeltaY
                clampPan()
                needsDisplay = true
            }
        } else {
            if event.modifierFlags.contains(.shift) && !isFitted {
                cancelTransformAnimation()
                pan.x += event.scrollingDeltaX
                pan.y += event.scrollingDeltaY
                clampPan()
                needsDisplay = true
            } else {
                let raw = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY * 10.0
                let clamped = min(max(raw, -40), 40)
                let sign: CGFloat = invert ? -1.0 : 1.0
                applyZoom(factor: exp(clamped * 0.025 * sign), at: cursor)
            }
        }
    }

    public override func magnify(with event: NSEvent) {
        reportPointerActivity()
        let invert = store?.settings.invertZoom ?? false
        let sign: CGFloat = invert ? -1.0 : 1.0
        let cursor = convert(event.locationInWindow, from: nil)
        applyZoom(factor: exp(event.magnification * sign), at: cursor)
        if event.phase == .ended || event.phase == .cancelled {
            syncPreviewZoomPercent(force: true)
        }
    }

    public override func rotate(with event: NSEvent) {
        reportPointerActivity()
        guard store?.settings.enableTwoFingerRotate == true, cgImage != nil else { return }

        if event.phase == .began || !isRotatingPreview {
            cancelTransformAnimation()
            isRotatingPreview = true
            rawPreviewRotationDegrees = previewRotationDegrees
            let (_, initSnap) = CanvasDrawingHelpers.magneticSnapRotation(previewRotationDegrees, threshold: 3.0)
            lastRotateSnappedCardinal = initSnap
        }

        let deltaCW = -Double(event.rotation)
        if abs(deltaCW) > 0.0001 {
            rawPreviewRotationDegrees += deltaCW
            let bypass = event.modifierFlags.contains(.option)
            let (snappedDeg, cardinal) = CanvasDrawingHelpers.magneticSnapRotation(
                rawPreviewRotationDegrees,
                threshold: 3.0,
                bypass: bypass
            )
            if let card = cardinal, card != lastRotateSnappedCardinal {
                SoundEffectService.shared.play(.snap)
            }
            lastRotateSnappedCardinal = cardinal
            previewRotationDegrees = snappedDeg
            activeRotateHUDDegrees = snappedDeg
            activeRotateHUDIsSnapped = (cardinal != nil)
            needsDisplay = true
        }

        if event.phase == .ended || event.phase == .cancelled {
            isRotatingPreview = false
            activeRotateHUDDegrees = nil
            activeRotateHUDIsSnapped = false
            lastRotateSnappedCardinal = nil
            syncPreviewZoomPercent(force: true)
            needsDisplay = true
        }
    }

    public override func swipe(with event: NSEvent) {
        guard isFitted else { return }
        if event.deltaX < 0 {
            store?.selectNextItem()
        } else if event.deltaX > 0 {
            store?.selectPreviousItem()
        }
    }

    // MARK: - NSDraggingSource (Drag Single or Multi-Selected Images to Dock / Canvas / Finder)

    public func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        return .copy
    }

    private func beginImageDragSession(at pt: CGPoint, dragEvent: NSEvent, activeItem: MediaItem) {
        let itemsToDrag: [MediaItem]
        if let store, store.selectedItemIDs.contains(activeItem.id), !store.selectedItems.isEmpty {
            itemsToDrag = store.selectedItems
        } else {
            itemsToDrag = [activeItem]
        }

        let ids = itemsToDrag.map(\.id)
        let jsonData = (try? JSONEncoder().encode(ids)) ?? Data("[]".utf8)
        let jsonString = String(data: jsonData, encoding: .utf8) ?? "[]"
        let payloadString = Self.mediaIDsPasteboardPrefix + jsonString

        let pbItem = NSPasteboardItem()
        pbItem.setString(payloadString, forType: .string)
        if let firstFileURL = itemsToDrag.first?.source.fileURL {
            pbItem.setData(firstFileURL.dataRepresentation, forType: .fileURL)
        }

        let draggingItem = NSDraggingItem(pasteboardWriter: pbItem)
        let preview = CanvasDrawingHelpers.makeDragPreviewImage(from: cgImage, count: itemsToDrag.count)
        let dragFrame = CGRect(
            x: pt.x - preview.size.width * 0.5,
            y: pt.y - preview.size.height * 0.5,
            width: preview.size.width,
            height: preview.size.height
        )
        draggingItem.setDraggingFrame(dragFrame, contents: preview)

        beginDraggingSession(with: [draggingItem], event: dragEvent, source: self)
    }

    // MARK: - Mouse Events

    public override func mouseMoved(with event: NSEvent) {
        reportPointerActivity()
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
        reportPointerActivity(force: true)
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt

        if store?.isColorPickerActive == true {
            sampleColor(at: pt)
            needsDisplay = true
            return
        }

        if event.clickCount >= 2 {
            dragOutStartEvent = nil
            didStartDragSession = false
            if event.clickCount % 2 == 0 {
                handleSmartDoubleClick(at: pt)
            }
            return
        }

        if !isFitted {
            isPanning = true
            panStartPoint = pt
            panDidExceedThreshold = false
            lastDragPoint = pt
            dragOutStartEvent = nil
            updateCursor()
        } else if currentItem != nil {
            dragOutStartEvent = event
            dragOutStartPoint = pt
            didStartDragSession = false
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt

        if store?.isColorPickerActive == true {
            sampleColor(at: pt)
            needsDisplay = true
            return
        }

        if isFitted, !didStartDragSession, dragOutStartEvent != nil, let item = currentItem {
            if hypot(pt.x - dragOutStartPoint.x, pt.y - dragOutStartPoint.y) >= dragHysteresisPt {
                didStartDragSession = true
                dragOutStartEvent = nil
                beginImageDragSession(at: pt, dragEvent: event, activeItem: item)
            }
            return
        }

        guard isPanning else { return }
        if !panDidExceedThreshold {
            guard hypot(pt.x - panStartPoint.x, pt.y - panStartPoint.y) >= dragHysteresisPt else { return }
            cancelTransformAnimation()
            panDidExceedThreshold = true
            pan.x += pt.x - panStartPoint.x
            pan.y += pt.y - panStartPoint.y
            lastDragPoint = pt
            clampPan()
            needsDisplay = true
            return
        }
        pan.x += pt.x - lastDragPoint.x
        pan.y += pt.y - lastDragPoint.y
        lastDragPoint = pt
        clampPan()
        needsDisplay = true
    }

    public override func mouseUp(with event: NSEvent) {
        isPanning = false
        panDidExceedThreshold = false
        dragOutStartEvent = nil
        didStartDragSession = false
        updateCursor()
    }

    // MARK: - Responder Copy / SelectAll & Keyboard (Zero System Beeps)

    @objc public func copy(_ sender: Any?) {
        let pb = NSPasteboard.general
        if let url = currentItem?.source.fileURL {
            pb.clearContents()
            pb.writeObjects([url as NSURL])
        } else if let cg = cgImage {
            pb.clearContents()
            let nsImg = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            pb.writeObjects([nsImg])
        }
    }

    public override func selectAll(_ sender: Any?) {
        store?.selectAllFiltered()
    }

    public override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Escape handling: Preview Mode priority (Eyedropper -> Info HUD -> Exit Preview) vs Split Mode
        if event.keyCode == 53 {
            if store?.isPreviewMode == true {
                if store?.isColorPickerActive == true {
                    store?.toggleColorPicker()
                } else if store?.showPreviewInfoHUD == true {
                    store?.showPreviewInfoHUD = false
                } else {
                    store?.exitPreviewMode()
                }
            } else if store?.isColorPickerActive == true {
                store?.toggleColorPicker()
            } else if store?.isSinglePreviewExpanded == true {
                store?.isSinglePreviewExpanded = false
            }
            return
        }

        // Tab in Preview Mode -> expand smoothly to full Studio Workspace
        if event.keyCode == 48 && mods.intersection([.command, .control, .option]).isEmpty && store?.isPreviewMode == true {
            store?.expandPreviewToWorkspace()
            return
        }

        // Direct Left/Right arrow navigation without beeping
        if mods.intersection([.command, .control, .option]).isEmpty {
            if event.keyCode == 123 {
                store?.selectPreviousItem()
                return
            }
            if event.keyCode == 124 {
                store?.selectNextItem()
                return
            }
        }

        if let action = ShortcutManager.shared.matchAction(
            for: event,
            allowedActions: [.prevImage, .nextImage, .toggleGrayscale, .toggleColorPicker]
        ) {
            switch action {
            case .prevImage:
                store?.selectPreviousItem()
                return
            case .nextImage:
                store?.selectNextItem()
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

        if mods.isEmpty, let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "f", "0":
                resetToFit(animated: true)
                return
            default:
                break
            }
        }

        // Never fall through unhandled non-command/non-control keys into super.keyDown (prevents NSBeep)
        if mods.intersection([.command, .control]).isEmpty {
            return
        }
        super.keyDown(with: event)
    }

    // MARK: - Cursor

    private func updateCursor() {
        if store?.isColorPickerActive == true {
            NSCursor.crosshair.set()
            return
        }
        if isPanning {
            NSCursor.closedHand.set()
            return
        }
        if !isFitted {
            NSCursor.openHand.set()
            return
        }
        NSCursor.arrow.set()
    }
}
