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
public final class SingleImageNSView: NSView, NSDraggingSource, NSSharingServicePickerDelegate {
    private struct SpringViewportAnimation {
        var logZoom: AppleSpring1D
        var panX: AppleSpring1D
        var panY: AppleSpring1D
        var rotation: AppleSpring1D
        var lastTimestamp: CFTimeInterval
        var targetZoom: CGFloat { exp(logZoom.target) }
        var targetPan: CGPoint { CGPoint(x: panX.target, y: panY.target) }
        var targetRotation: Double { Double(rotation.target) }
        var isSettled: Bool {
            logZoom.isSettled && panX.isSettled && panY.isSettled && rotation.isSettled
        }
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
    private var lastPreviewZoomStepID: Int = 0
    private var lastAnimTogglePlayTrigger: Int = 0
    private var lastAnimStepID: Int = 0
    private var lastAnimSeekID: Int = 0
    private var lastAnimExportTrigger: Int = 0
    private var lastPreviewZoomSyncTime: CFTimeInterval = 0
    private var lastPointerActivityReportTime: CFTimeInterval = 0

    // Animated image sequence (GIF / APNG / animated WebP)
    private var animatedSequence: AnimatedImageSequence?
    private var animatedFrameIndex: Int = 0
    private var isAnimationPlaying: Bool = true
    private var animationTimer: Timer?
    private var animationLoadTask: Task<Void, Never>?

    // Precision Loupe Magnifier state
    private var loupeMagnification: CGFloat = 2.5

    // Pan, rubber-band pinch & inertial momentum state
    private var isPanning: Bool = false
    private var panStartPoint: CGPoint = .zero
    private var panDidExceedThreshold: Bool = false
    private var lastDragPoint: CGPoint = .zero
    private var lastDragTimestamp: CFTimeInterval = 0
    private var dragVelocity: CGPoint = .zero
    private var inertiaVelocity: CGPoint = .zero
    private var inertiaTimer: Timer?
    private var lastInertiaTimestamp: CFTimeInterval = 0
    private var rawPinchZoom: CGFloat = 1.0
    private var isPinching: Bool = false
    private var rawPanUnclamped: CGPoint = .zero
    private var dragOutStartEvent: NSEvent?
    private var dragOutStartPoint: CGPoint = .zero
    private var didStartDragSession: Bool = false

    // Dirty-check cache (avoid unconditional redraws on unrelated AppStore publishes)
    private var lastSyncedGrayscale: Bool?
    private var lastSyncedColorPicker: Bool?
    private var lastSyncedPickedColor: PickedColor?
    private var lastSyncedAppearance: AppAppearance?
    private var lastSyncedFlipH: Bool?
    private var lastSyncedFlipV: Bool?
    private var lastSyncedLoupe: Bool?
    private var lastSyncedAnimSpeed: Double?
    private var lastContextClickPoint: CGPoint = .zero

    // Non-blocking loading spinner & 120Hz Apple Photos Spring physics animation
    private var spinnerTimer: Timer?
    private var spinnerPhase: CGFloat = 0
    private var springAnimation: SpringViewportAnimation?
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
        animationLoadTask?.cancel()
        spinnerTimer?.invalidate()
        transformAnimationTimer?.invalidate()
        inertiaTimer?.invalidate()
        animationTimer?.invalidate()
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
            stopInertia()
            pauseAnimationTimer()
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
            if animatedSequence != nil && isAnimationPlaying {
                scheduleNextAnimationFrame()
            }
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
            lastPreviewZoomStepID = store.previewZoomStepTrigger.id
            lastAnimTogglePlayTrigger = store.animationTogglePlayTrigger
            lastAnimStepID = store.animationStepTrigger.id
            lastAnimSeekID = store.animationSeekTrigger.id
            lastAnimExportTrigger = store.animationExportFrameTrigger
        }

        if item?.id != currentItemID {
            cancelTransformAnimation()
            stopInertia()
            stopAnimatedImage()
            currentItem = item
            currentItemID = item?.id
            zoomMultiplier = 1.0
            pan = .zero
            rawPinchZoom = 1.0
            isPinching = false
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

        // Handle Zoom step triggers (Cmd+ / Cmd-) in BOTH Lightbox & Browser Split Preview
        if isViewActive && store.previewZoomStepTrigger.id != lastPreviewZoomStepID {
            lastPreviewZoomStepID = store.previewZoomStepTrigger.id
            applySpringZoomStep(factor: store.previewZoomStepTrigger.factor, around: CGPoint(x: bounds.midX, y: bounds.midY), deferZoomSync: true)
            dirty = true
        } else if !isViewActive {
            lastPreviewZoomStepID = store.previewZoomStepTrigger.id
        }

        // Handle Animation playback controls (GIF / APNG / animated WebP)
        if isViewActive && animatedSequence != nil {
            if store.animationTogglePlayTrigger != lastAnimTogglePlayTrigger {
                lastAnimTogglePlayTrigger = store.animationTogglePlayTrigger
                toggleAnimationPlayback()
                dirty = true
            }
            if store.animationStepTrigger.id != lastAnimStepID {
                lastAnimStepID = store.animationStepTrigger.id
                stepAnimationFrame(delta: store.animationStepTrigger.delta)
                dirty = true
            }
            if store.animationSeekTrigger.id != lastAnimSeekID {
                lastAnimSeekID = store.animationSeekTrigger.id
                seekAnimationFrame(to: store.animationSeekTrigger.frame)
                dirty = true
            }
            if store.animationExportFrameTrigger != lastAnimExportTrigger {
                lastAnimExportTrigger = store.animationExportFrameTrigger
                if let item = currentItem, let seq = animatedSequence, !seq.frames.isEmpty {
                    let idx = min(max(animatedFrameIndex, 0), seq.frames.count - 1)
                    let frameImg = seq.frames[idx].image
                    DispatchQueue.main.async { [weak store] in
                        store?.exportAnimationFrame(for: item, frameIndex: idx, image: frameImg)
                    }
                }
            }
            if lastSyncedAnimSpeed != store.animationSpeedMultiplier {
                lastSyncedAnimSpeed = store.animationSpeedMultiplier
                if isAnimationPlaying {
                    scheduleNextAnimationFrame()
                }
            }
        } else {
            lastAnimTogglePlayTrigger = store.animationTogglePlayTrigger
            lastAnimStepID = store.animationStepTrigger.id
            lastAnimSeekID = store.animationSeekTrigger.id
            lastAnimExportTrigger = store.animationExportFrameTrigger
            lastSyncedAnimSpeed = store.animationSpeedMultiplier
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
        if lastSyncedFlipH != store.previewFlipHorizontal {
            lastSyncedFlipH = store.previewFlipHorizontal
            dirty = true
        }
        if lastSyncedFlipV != store.previewFlipVertical {
            lastSyncedFlipV = store.previewFlipVertical
            dirty = true
        }
        if lastSyncedLoupe != store.previewLoupeActive {
            lastSyncedLoupe = store.previewLoupeActive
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
        animationLoadTask?.cancel()
        stopAnimatedImage()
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

        if AnimatedImageDecoder.mayBeAnimated(source: source) {
            animationLoadTask = Task { [weak self] in
                let seq = await Task.detached(priority: .userInitiated) {
                    AnimatedImageDecoder.decodeIfAnimated(source: source)
                }.value
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.currentItemID == targetID, let seq else { return }
                    self.startAnimatedImage(seq)
                }
            }
        }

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

    // MARK: - Animated Image Playback (GIF / APNG / Animated WebP)

    private func startAnimatedImage(_ sequence: AnimatedImageSequence) {
        stopAnimatedImage()
        animatedSequence = sequence
        animatedFrameIndex = 0
        isAnimationPlaying = true
        cgImage = sequence.frames.first?.image
        syncAnimationHUD()
        updateSpinnerState()
        if isViewActive {
            scheduleNextAnimationFrame()
        }
        needsDisplay = true
    }

    private func stopAnimatedImage() {
        pauseAnimationTimer()
        animatedSequence = nil
        animatedFrameIndex = 0
        isAnimationPlaying = true
        if let store, store.hudState.animationFrameCount != 0 {
            DispatchQueue.main.async { [weak store] in
                store?.hudState.animationFrameCount = 0
                store?.hudState.animationFrameIndex = 0
                store?.hudState.animationIsPlaying = true
            }
        }
    }

    private func pauseAnimationTimer() {
        animationTimer?.invalidate()
        animationTimer = nil
    }

    private func scheduleNextAnimationFrame() {
        pauseAnimationTimer()
        guard isViewActive, isAnimationPlaying, let seq = animatedSequence, seq.frameCount > 1 else { return }
        let idx = min(max(animatedFrameIndex, 0), seq.frameCount - 1)
        let speed = max(store?.animationSpeedMultiplier ?? 1.0, 0.25)
        let delay = max(seq.frames[idx].duration / speed, 0.016)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.advanceAnimationFrame()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    private func advanceAnimationFrame() {
        guard isViewActive, isAnimationPlaying, let seq = animatedSequence, seq.frameCount > 1 else { return }
        animatedFrameIndex = (animatedFrameIndex + 1) % seq.frameCount
        cgImage = seq.frames[animatedFrameIndex].image
        if store?.isGrayscalePreview == true {
            grayCGImage = nil
            grayInFlightKey = nil
            ensureGrayscaleCache()
        }
        syncAnimationHUD()
        needsDisplay = true
        scheduleNextAnimationFrame()
    }

    private func toggleAnimationPlayback() {
        guard animatedSequence != nil else { return }
        isAnimationPlaying.toggle()
        if isAnimationPlaying {
            scheduleNextAnimationFrame()
        } else {
            pauseAnimationTimer()
        }
        syncAnimationHUD()
    }

    private func stepAnimationFrame(delta: Int) {
        guard let seq = animatedSequence, seq.frameCount > 1 else { return }
        isAnimationPlaying = false
        pauseAnimationTimer()
        let next = ((animatedFrameIndex + delta) % seq.frameCount + seq.frameCount) % seq.frameCount
        animatedFrameIndex = next
        cgImage = seq.frames[next].image
        syncAnimationHUD()
        needsDisplay = true
    }

    private func seekAnimationFrame(to frame: Int) {
        guard let seq = animatedSequence, seq.frameCount > 1 else { return }
        let clamped = min(max(frame, 0), seq.frameCount - 1)
        animatedFrameIndex = clamped
        cgImage = seq.frames[clamped].image
        syncAnimationHUD()
        needsDisplay = true
    }

    private func syncAnimationHUD() {
        guard let store else { return }
        let count = animatedSequence?.frameCount ?? 0
        let idx = animatedFrameIndex
        let playing = isAnimationPlaying
        let speed = store.animationSpeedMultiplier
        DispatchQueue.main.async { [weak store] in
            guard let store else { return }
            if store.hudState.animationFrameCount != count {
                store.hudState.animationFrameCount = count
            }
            if store.hudState.animationFrameIndex != idx {
                store.hudState.animationFrameIndex = idx
            }
            if store.hudState.animationIsPlaying != playing {
                store.hudState.animationIsPlaying = playing
            }
            if store.hudState.animationSpeed != speed {
                store.hudState.animationSpeed = speed
            }
        }
    }

    // MARK: - 120Hz Apple Photos Spring Physics & Inertial Pan

    private func cancelTransformAnimation() {
        springAnimation = nil
        transformAnimationTimer?.invalidate()
        transformAnimationTimer = nil
    }

    private func stopInertia() {
        inertiaVelocity = .zero
        inertiaTimer?.invalidate()
        inertiaTimer = nil
    }

    private func animateTransform(
        toZoom targetZoom: CGFloat,
        toPan targetPan: CGPoint,
        toRotation targetRotation: Double,
        animated: Bool,
        response: CGFloat = 0.32,
        dampingRatio: CGFloat = 0.88,
        deferZoomSync: Bool = false
    ) {
        stopInertia()
        let safeTargetZoom = max(targetZoom, 0.05)
        let shouldAnimate = animated && (store?.animationsEnabled ?? true) && bounds.width > 20 && bounds.height > 20
        guard shouldAnimate else {
            cancelTransformAnimation()
            zoomMultiplier = safeTargetZoom
            pan = targetPan
            previewRotationDegrees = CanvasDrawingHelpers.normalizedAngle360(targetRotation)
            rawPreviewRotationDegrees = previewRotationDegrees
            if safeTargetZoom > 1.35 {
                upgradeToFullResolutionIfNeeded()
            }
            syncPreviewZoomPercent(deferToNextRunLoop: deferZoomSync, force: true)
            needsDisplay = true
            return
        }

        if safeTargetZoom > 1.35 {
            upgradeToFullResolutionIfNeeded()
        }

        // Preserve existing velocities when retargeting mid-flight (authentic Apple Photos continuous spring feel)
        let prevLogVel = springAnimation?.logZoom.velocity ?? 0
        let prevPanXVel = springAnimation?.panX.velocity ?? 0
        let prevPanYVel = springAnimation?.panY.velocity ?? 0
        let prevRotVel = springAnimation?.rotation.velocity ?? 0

        springAnimation = SpringViewportAnimation(
            logZoom: AppleSpring1D(
                value: log(max(zoomMultiplier, 0.05)),
                target: log(safeTargetZoom),
                velocity: prevLogVel,
                response: response,
                dampingRatio: dampingRatio
            ),
            panX: AppleSpring1D(
                value: pan.x,
                target: targetPan.x,
                velocity: prevPanXVel,
                response: response,
                dampingRatio: dampingRatio
            ),
            panY: AppleSpring1D(
                value: pan.y,
                target: targetPan.y,
                velocity: prevPanYVel,
                response: response,
                dampingRatio: dampingRatio
            ),
            rotation: AppleSpring1D(
                value: CGFloat(previewRotationDegrees),
                target: CGFloat(targetRotation),
                velocity: prevRotVel,
                response: response,
                dampingRatio: dampingRatio
            ),
            lastTimestamp: CACurrentMediaTime()
        )

        if transformAnimationTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.stepTransformAnimation()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            transformAnimationTimer = timer
        }
    }

    private func stepTransformAnimation() {
        guard var anim = springAnimation else {
            cancelTransformAnimation()
            return
        }
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(max(now - anim.lastTimestamp, 1.0 / 240.0), 0.04))
        anim.lastTimestamp = now

        anim.logZoom.step(dt: dt)
        anim.panX.step(dt: dt)
        anim.panY.step(dt: dt)
        anim.rotation.step(dt: dt)

        zoomMultiplier = exp(anim.logZoom.value)
        pan = CGPoint(x: anim.panX.value, y: anim.panY.value)
        previewRotationDegrees = Double(anim.rotation.value)

        if anim.isSettled {
            zoomMultiplier = anim.targetZoom
            pan = anim.targetPan
            previewRotationDegrees = CanvasDrawingHelpers.normalizedAngle360(anim.targetRotation)
            rawPreviewRotationDegrees = previewRotationDegrees
            cancelTransformAnimation()
            syncPreviewZoomPercent(force: true)
            needsDisplay = true
            return
        }

        springAnimation = anim
        syncPreviewZoomPercent(force: false)
        needsDisplay = true
    }

    private func panBounds(forZoom targetZoom: CGFloat) -> (maxX: CGFloat, maxY: CGFloat) {
        guard let image = cgImage else { return (0, 0) }
        let scale = fitScale(for: image) * targetZoom
        let drawnW = CGFloat(image.width) * scale
        let drawnH = CGFloat(image.height) * scale
        let maxOffsetX = max((drawnW - bounds.width) * 0.5 + 32, 0)
        let maxOffsetY = max((drawnH - bounds.height) * 0.5 + 32, 0)
        return (maxOffsetX, maxOffsetY)
    }

    private func clampedPan(_ candidate: CGPoint, forZoom targetZoom: CGFloat) -> CGPoint {
        if targetZoom <= 1.01 { return .zero }
        let lim = panBounds(forZoom: targetZoom)
        return CGPoint(
            x: min(max(candidate.x, -lim.maxX), lim.maxX),
            y: min(max(candidate.y, -lim.maxY), lim.maxY)
        )
    }

    private func rubberBandPan(_ candidate: CGPoint, forZoom targetZoom: CGFloat) -> CGPoint {
        let lim = panBounds(forZoom: targetZoom)
        return CGPoint(
            x: AppleSpringViewportPhysics.rubberBandClamp(value: candidate.x, min: -lim.maxX, max: lim.maxX, dimension: max(bounds.width * 0.45, 120)),
            y: AppleSpringViewportPhysics.rubberBandClamp(value: candidate.y, min: -lim.maxY, max: lim.maxY, dimension: max(bounds.height * 0.45, 120))
        )
    }

    private func bounceBackIfNeeded() {
        let clampedZoom = min(max(zoomMultiplier, 1.0), maxZoomMult)
        let targetPan = clampedPan(pan, forZoom: clampedZoom)
        let needsZoomBounce = abs(zoomMultiplier - clampedZoom) > 0.004
        let needsPanBounce = hypot(pan.x - targetPan.x, pan.y - targetPan.y) > 0.8
        if needsZoomBounce || needsPanBounce {
            animateTransform(
                toZoom: clampedZoom,
                toPan: targetPan,
                toRotation: previewRotationDegrees,
                animated: true,
                response: 0.36,
                dampingRatio: 0.84
            )
        }
    }

    private func startPanInertia(initialVelocity: CGPoint) {
        stopInertia()
        guard (store?.animationsEnabled ?? true), hypot(initialVelocity.x, initialVelocity.y) > 45 else {
            bounceBackIfNeeded()
            return
        }
        inertiaVelocity = initialVelocity
        lastInertiaTimestamp = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stepPanInertia()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        inertiaTimer = timer
    }

    private func stepPanInertia() {
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(max(now - lastInertiaTimestamp, 1.0 / 240.0), 0.04))
        lastInertiaTimestamp = now

        let lim = panBounds(forZoom: zoomMultiplier)
        let outOfBoundsX = pan.x < -lim.maxX || pan.x > lim.maxX
        let outOfBoundsY = pan.y < -lim.maxY || pan.y > lim.maxY

        // Apply extra braking when gliding past image edges so bounce-back feels authentically Apple Photos
        let decel: CGFloat = (outOfBoundsX || outOfBoundsY) ? 18.0 : 5.8
        pan.x += inertiaVelocity.x * dt
        pan.y += inertiaVelocity.y * dt
        inertiaVelocity = AppleSpringViewportPhysics.decayVelocity(inertiaVelocity, dt: dt, decelerationPerSecond: decel)

        if inertiaVelocity == .zero || ((outOfBoundsX || outOfBoundsY) && hypot(inertiaVelocity.x, inertiaVelocity.y) < 120) {
            stopInertia()
            bounceBackIfNeeded()
            return
        }
        needsDisplay = true
    }

    private func resetToFit(animated: Bool = true, deferZoomSync: Bool = false) {
        lastRotateSnappedCardinal = nil
        isRotatingPreview = false
        activeRotateHUDDegrees = nil
        activeRotateHUDIsSnapped = false
        store?.resetPreviewFlip()
        let currentRot = springAnimation?.targetRotation ?? previewRotationDegrees
        let shortestToZero = currentRot + CanvasDrawingHelpers.shortestAngleDelta(from: currentRot, to: 0.0)
        animateTransform(
            toZoom: 1.0,
            toPan: .zero,
            toRotation: shortestToZero,
            animated: animated,
            response: 0.34,
            dampingRatio: 0.88,
            deferZoomSync: deferZoomSync
        )
    }

    private func rotateBy90(clockwise: Bool, deferZoomSync: Bool = false) {
        let baseRot = springAnimation?.targetRotation ?? previewRotationDegrees
        let baseZoom = springAnimation?.targetZoom ?? zoomMultiplier
        let basePan = springAnimation?.targetPan ?? pan
        let snappedBase = (baseRot / 90.0).rounded() * 90.0
        let targetRot = snappedBase + (clockwise ? 90.0 : -90.0)
        SoundEffectService.shared.play(.snap)
        animateTransform(
            toZoom: baseZoom,
            toPan: basePan,
            toRotation: targetRot,
            animated: true,
            response: 0.28,
            dampingRatio: 0.86,
            deferZoomSync: deferZoomSync
        )
    }

    /// Cursor-anchored smooth Apple Photos spring zoom step (used by mouse wheel & Cmd+/Cmd-).
    private func applySpringZoomStep(factor: CGFloat, around viewPoint: CGPoint, deferZoomSync: Bool = false) {
        guard factor.isFinite, factor > 0 else { return }
        let baseZoom = springAnimation?.targetZoom ?? zoomMultiplier
        let basePan = springAnimation?.targetPan ?? pan
        let baseRot = springAnimation?.targetRotation ?? previewRotationDegrees

        let targetZoom = min(max(baseZoom * factor, 1.0), maxZoomMult)
        let ratio = targetZoom / max(baseZoom, 0.0001)
        let relX = viewPoint.x - bounds.midX
        let relY = viewPoint.y - bounds.midY
        let rawPan = CGPoint(
            x: relX - (relX - basePan.x) * ratio,
            y: relY - (relY - basePan.y) * ratio
        )
        let finalPan = clampedPan(rawPan, forZoom: targetZoom)

        animateTransform(
            toZoom: targetZoom,
            toPan: finalPan,
            toRotation: baseRot,
            animated: true,
            response: 0.24,
            dampingRatio: 0.92,
            deferZoomSync: deferZoomSync
        )
    }

    private func applyZoom(factor: CGFloat, at viewPoint: CGPoint, allowRubberBand: Bool = false) {
        guard factor.isFinite, factor > 0 else { return }
        cancelTransformAnimation()
        stopInertia()

        let oldZoom = zoomMultiplier
        let newZoom: CGFloat
        if allowRubberBand {
            rawPinchZoom = max(rawPinchZoom * factor, 0.2)
            newZoom = AppleSpringViewportPhysics.rubberBandZoom(
                rawZoom: rawPinchZoom,
                minZoom: 1.0,
                maxZoom: maxZoomMult
            )
        } else {
            newZoom = min(max(oldZoom * factor, 1.0), maxZoomMult)
            rawPinchZoom = newZoom
        }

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
                // Soft rubber-band pull toward center while pinching below Fit
                pan.x *= 0.78
                pan.y *= 0.78
            } else {
                pan.x *= 0.85
                pan.y *= 0.85
            }
        } else if !allowRubberBand {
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
        let effectiveZoom = springAnimation?.targetZoom ?? zoomMultiplier
        let currentRot = springAnimation?.targetRotation ?? previewRotationDegrees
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

        var nx = (localX + drawRect.width * 0.5) / drawRect.width
        var ny = (localY + drawRect.height * 0.5) / drawRect.height
        if store.previewFlipHorizontal { nx = 1.0 - nx }
        if store.previewFlipVertical { ny = 1.0 - ny }
        let normPt = CGPoint(x: nx, y: ny)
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

            let flipH = store?.previewFlipHorizontal ?? false
            let flipV = store?.previewFlipVertical ?? false
            CanvasDrawingHelpers.drawFlippedCGImage(
                renderImg,
                in: drawRect,
                context: ctx,
                rotationDegrees: previewRotationDegrees,
                flipHorizontal: flipH,
                flipVertical: flipV,
                interpolation: quality
            )

            // Precision Apple-Style Circular Loupe Magnifier (2.0x–6.0x cursor loupe without disturbing Fit view!)
            if store?.previewLoupeActive == true, let cursor = hoverPoint {
                drawPrecisionLoupe(
                    at: cursor,
                    image: renderImg,
                    drawRect: drawRect,
                    flipHorizontal: flipH,
                    flipVertical: flipV,
                    context: ctx,
                    isDark: isDark
                )
            }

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

    // MARK: - Precision Circular Glass Loupe Magnifier

    private func drawPrecisionLoupe(
        at cursor: CGPoint,
        image: CGImage,
        drawRect: CGRect,
        flipHorizontal: Bool,
        flipVertical: Bool,
        context ctx: CGContext,
        isDark: Bool
    ) {
        let radius: CGFloat = 88
        // Keep loupe smoothly inside viewport bounds while remaining centered around cursor
        let cx = min(max(cursor.x, radius + 12), bounds.width - radius - 12)
        let cy = min(max(cursor.y, radius + 12), bounds.height - radius - 12)
        let loupeRect = CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)

        // Compute magnified drawRect anchored on exact cursor point
        let mag = loupeMagnification
        let magW = drawRect.width * mag
        let magH = drawRect.height * mag
        let relX = (cursor.x - drawRect.midX) * mag
        let relY = (cursor.y - drawRect.midY) * mag
        let magRect = CGRect(
            x: cx - relX - magW * 0.5,
            y: cy - relY - magH * 0.5,
            width: magW,
            height: magH
        )

        // Outer soft drop shadow
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 18, color: NSColor.black.withAlphaComponent(0.55).cgColor)
        ctx.setFillColor((isDark ? NSColor(calibratedWhite: 0.08, alpha: 1.0) : NSColor(calibratedWhite: 0.94, alpha: 1.0)).cgColor)
        ctx.fillEllipse(in: loupeRect)
        ctx.restoreGState()

        // Clipped magnified image inside circular glass lens
        ctx.saveGState()
        ctx.addEllipse(in: loupeRect)
        ctx.clip()
        CanvasDrawingHelpers.drawFlippedCGImage(
            image,
            in: magRect,
            context: ctx,
            rotationDegrees: previewRotationDegrees,
            flipHorizontal: flipHorizontal,
            flipVertical: flipVertical,
            interpolation: (zoomMultiplier * mag) >= 3.5 ? .none : .high
        )

        // Subtle center reticle crosshair
        ctx.setStrokeColor(NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 0.72).cgColor)
        ctx.setLineWidth(1.0)
        ctx.move(to: CGPoint(x: cx - 7, y: cy))
        ctx.addLine(to: CGPoint(x: cx + 7, y: cy))
        ctx.move(to: CGPoint(x: cx, y: cy - 7))
        ctx.addLine(to: CGPoint(x: cx, y: cy + 7))
        ctx.strokePath()
        ctx.restoreGState()

        // Crisp Apple-style dual bezel ring
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.88).cgColor)
        ctx.setLineWidth(2.2)
        ctx.strokeEllipse(in: loupeRect)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.32).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: loupeRect.insetBy(dx: 1.5, dy: 1.5))
        ctx.restoreGState()

        // Bottom magnification readout badge
        let badgeText = String(format: "%.1fx", Double(mag))
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let txtSize = (badgeText as NSString).size(withAttributes: attrs)
        let pillW = txtSize.width + 14
        let pillH: CGFloat = 18
        let pillRect = CGRect(x: cx - pillW * 0.5, y: loupeRect.maxY - pillH - 6, width: pillW, height: pillH)
        let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 9, yRadius: 9)
        NSColor.black.withAlphaComponent(0.72).setFill()
        pillPath.fill()
        (badgeText as NSString).draw(
            at: CGPoint(x: pillRect.minX + 7, y: pillRect.minY + (pillH - txtSize.height) * 0.5),
            withAttributes: attrs
        )
    }

    // MARK: - Magic Trackpad & Mouse Gestures (Apple Photos Spring & Rubber-Band)

    public override func scrollWheel(with event: NSEvent) {
        reportPointerActivity()
        let preset = store?.settings.gesturePreset ?? .macNative
        let invert = store?.settings.invertZoom ?? false
        let isTrackpad = event.hasPreciseScrollingDeltas
        let cursor = convert(event.locationInWindow, from: nil)

        // When Loupe Magnifier is active, scrolling adjusts Loupe magnification (2.0x–6.0x)
        if store?.previewLoupeActive == true {
            let delta = isTrackpad ? event.scrollingDeltaY * 0.015 : (event.scrollingDeltaY != 0 ? event.scrollingDeltaY * 0.08 : event.deltaY * 0.35)
            loupeMagnification = min(max(loupeMagnification + delta, 2.0), 6.0)
            needsDisplay = true
            return
        }

        if isTrackpad {
            if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
                let sign: CGFloat = invert ? -1.0 : 1.0
                if event.phase == .began {
                    rawPinchZoom = zoomMultiplier
                }
                applyZoom(factor: exp(event.scrollingDeltaY * 0.008 * sign), at: cursor, allowRubberBand: true)
                if event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended {
                    bounceBackIfNeeded()
                    syncPreviewZoomPercent(force: true)
                }
                return
            }

            if preset == .classicWheel && !event.modifierFlags.contains(.shift) {
                let sign: CGFloat = invert ? -1.0 : 1.0
                let clamped = min(max(event.scrollingDeltaY * 0.45, -40), 40)
                applyZoom(factor: exp(clamped * 0.02 * sign), at: cursor, allowRubberBand: true)
                if event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended {
                    bounceBackIfNeeded()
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
                        store?.stopSlideshow()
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
                stopInertia()
                if event.phase == .began {
                    rawPanUnclamped = pan
                }
                let isMomentum = !event.momentumPhase.isEmpty
                if isMomentum {
                    pan.x += event.scrollingDeltaX
                    pan.y += event.scrollingDeltaY
                    pan = rubberBandPan(pan, forZoom: zoomMultiplier)
                } else {
                    rawPanUnclamped.x += event.scrollingDeltaX
                    rawPanUnclamped.y += event.scrollingDeltaY
                    pan = rubberBandPan(rawPanUnclamped, forZoom: zoomMultiplier)
                }
                needsDisplay = true
                if event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended || event.momentumPhase == .cancelled {
                    bounceBackIfNeeded()
                }
            }
        } else {
            if event.modifierFlags.contains(.shift) && !isFitted {
                cancelTransformAnimation()
                stopInertia()
                pan.x += event.scrollingDeltaX
                pan.y += event.scrollingDeltaY
                clampPan()
                needsDisplay = true
            } else {
                // Traditional mouse wheel: silky cursor-anchored Apple spring zoom!
                let raw = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY * 10.0
                let clamped = min(max(raw, -40), 40)
                let sign: CGFloat = invert ? -1.0 : 1.0
                applySpringZoomStep(factor: exp(clamped * 0.032 * sign), around: cursor)
            }
        }
    }

    public override func magnify(with event: NSEvent) {
        reportPointerActivity()
        let invert = store?.settings.invertZoom ?? false
        let sign: CGFloat = invert ? -1.0 : 1.0
        let cursor = convert(event.locationInWindow, from: nil)

        if event.phase == .began || !isPinching {
            isPinching = true
            rawPinchZoom = zoomMultiplier
            cancelTransformAnimation()
            stopInertia()
        }

        applyZoom(factor: exp(event.magnification * sign), at: cursor, allowRubberBand: true)

        if event.phase == .ended || event.phase == .cancelled {
            isPinching = false
            bounceBackIfNeeded()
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
        } else if store?.previewLoupeActive == true {
            needsDisplay = true
        }
        updateCursor()
    }

    public override func mouseExited(with event: NSEvent) {
        hoverPoint = nil
        NSCursor.arrow.set()
        if store?.isColorPickerActive == true || store?.previewLoupeActive == true {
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
            stopInertia()
            if event.clickCount % 2 == 0 {
                handleSmartDoubleClick(at: pt)
            }
            return
        }

        if !isFitted {
            cancelTransformAnimation()
            stopInertia()
            isPanning = true
            panStartPoint = pt
            panDidExceedThreshold = false
            lastDragPoint = pt
            lastDragTimestamp = CACurrentMediaTime()
            dragVelocity = .zero
            rawPanUnclamped = pan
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
        let now = CACurrentMediaTime()
        if !panDidExceedThreshold {
            guard hypot(pt.x - panStartPoint.x, pt.y - panStartPoint.y) >= dragHysteresisPt else { return }
            cancelTransformAnimation()
            stopInertia()
            panDidExceedThreshold = true
            rawPanUnclamped.x += pt.x - panStartPoint.x
            rawPanUnclamped.y += pt.y - panStartPoint.y
            pan = rubberBandPan(rawPanUnclamped, forZoom: zoomMultiplier)
            lastDragPoint = pt
            lastDragTimestamp = now
            needsDisplay = true
            return
        }

        let dx = pt.x - lastDragPoint.x
        let dy = pt.y - lastDragPoint.y
        let dt = max(now - lastDragTimestamp, 1.0 / 240.0)
        // Exponential moving average for smooth release velocity
        let instVx = dx / CGFloat(dt)
        let instVy = dy / CGFloat(dt)
        dragVelocity = CGPoint(
            x: dragVelocity.x * 0.45 + instVx * 0.55,
            y: dragVelocity.y * 0.45 + instVy * 0.55
        )
        rawPanUnclamped.x += dx
        rawPanUnclamped.y += dy
        pan = rubberBandPan(rawPanUnclamped, forZoom: zoomMultiplier)
        lastDragPoint = pt
        lastDragTimestamp = now
        needsDisplay = true
    }

    public override func mouseUp(with event: NSEvent) {
        let wasPanning = isPanning && panDidExceedThreshold
        let releaseVel = (CACurrentMediaTime() - lastDragTimestamp < 0.08) ? dragVelocity : .zero
        isPanning = false
        panDidExceedThreshold = false
        dragOutStartEvent = nil
        didStartDragSession = false
        dragVelocity = .zero
        updateCursor()

        if wasPanning {
            let lim = panBounds(forZoom: zoomMultiplier)
            let isOutOfBounds = pan.x < -lim.maxX || pan.x > lim.maxX || pan.y < -lim.maxY || pan.y > lim.maxY
            if isOutOfBounds {
                bounceBackIfNeeded()
            } else {
                startPanInertia(initialVelocity: releaseVel)
            }
        }
    }

    // MARK: - Native Apple-Grade Right-Click Context Menu (Copy, Convert, AirDrop, Open With, Vision AI, Tools)

    public override func menu(for event: NSEvent) -> NSMenu? {
        guard let store, let item = currentItem else { return nil }
        StudioTooltipManager.shared.hide()
        lastContextClickPoint = convert(event.locationInWindow, from: nil)

        let l10n = store.l10n
        let menu = NSMenu(title: item.name)
        menu.autoenablesItems = false

        func makeItem(_ title: String, symbol: String, action: Selector?, enabled: Bool = true, represented: Any? = nil, state: NSControl.StateValue = .off) -> NSMenuItem {
            let mi = NSMenuItem(title: title, action: action, keyEquivalent: "")
            mi.target = self
            mi.isEnabled = enabled
            mi.representedObject = represented
            mi.state = state
            if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
                img.isTemplate = true
                mi.image = img
            }
            return mi
        }

        // 1. Copy Submenu (Bitmap, File, Path, Vision Subject Cutout, Vision Live Text OCR)
        let copyParent = makeItem(l10n.t("context.copy.menu"), symbol: "doc.on.doc", action: nil)
        let copySub = NSMenu(title: l10n.t("context.copy.menu"))
        copySub.autoenablesItems = false
        copySub.addItem(makeItem(l10n.t("context.copy.image"), symbol: "photo.on.rectangle", action: #selector(ctxCopyImage(_:))))
        copySub.addItem(makeItem(l10n.t("context.copy.file"), symbol: "doc", action: #selector(ctxCopyFile(_:)), enabled: !item.source.isArchiveEntry))
        copySub.addItem(makeItem(l10n.t("context.copy.path"), symbol: "link", action: #selector(ctxCopyPath(_:))))
        copySub.addItem(.separator())
        copySub.addItem(makeItem(l10n.t("context.vision.copySubject"), symbol: "person.and.background.dotted", action: #selector(ctxCopySubject(_:)), enabled: !store.isVisionProcessing))
        copySub.addItem(makeItem(l10n.t("context.vision.copyText"), symbol: "text.viewfinder", action: #selector(ctxCopyOCRText(_:)), enabled: !store.isVisionProcessing))
        copyParent.submenu = copySub
        menu.addItem(copyParent)

        // 2. Quick Convert & Privacy Submenu (One-Click Sibling Copy + Save As + Strip EXIF/GPS + Export Subject)
        let convParent = makeItem(l10n.t("context.convert.menu"), symbol: "arrow.triangle.2.circlepath", action: nil)
        let convSub = NSMenu(title: l10n.t("context.convert.menu"))
        convSub.autoenablesItems = false
        for fmt in ImageExportFormat.allCases {
            convSub.addItem(makeItem(
                l10n.t("context.convert.toFormat", fmt.displayName),
                symbol: "doc.badge.arrow.up",
                action: #selector(ctxQuickConvert(_:)),
                represented: fmt.rawValue
            ))
        }
        convSub.addItem(.separator())
        convSub.addItem(makeItem(l10n.t("context.convert.saveAs"), symbol: "square.and.arrow.down", action: #selector(ctxConvertSaveAs(_:))))
        convSub.addItem(makeItem(l10n.t("context.privacy.stripMetadata"), symbol: "hand.raised.shield", action: #selector(ctxStripMetadata(_:))))
        convSub.addItem(makeItem(l10n.t("context.vision.exportSubject"), symbol: "sparkles.rectangle.stack", action: #selector(ctxExportSubjectPNG(_:)), enabled: !store.isVisionProcessing))
        if animatedSequence != nil {
            convSub.addItem(makeItem(l10n.t("animation.exportFrame"), symbol: "film", action: #selector(ctxExportAnimationFrame(_:))))
        }
        convParent.submenu = convSub
        menu.addItem(convParent)

        // 3. Native Share / AirDrop (NSSharingServicePicker)
        menu.addItem(makeItem(l10n.t("context.share.airdrop"), symbol: "square.and.arrow.up", action: #selector(ctxShowSharePicker(_:))))

        // 4. Open With Submenu (Live installed macOS apps with crisp icons)
        if let fileURL = item.source.fileURL {
            let appURLs = NSWorkspace.shared.urlsForApplications(toOpen: fileURL)
                .filter { $0.lastPathComponent != "LoopView.app" }
            if !appURLs.isEmpty {
                let openWithParent = makeItem(l10n.t("context.openWith"), symbol: "arrow.up.forward.app", action: nil)
                let openSub = NSMenu(title: l10n.t("context.openWith"))
                openSub.autoenablesItems = false
                for appURL in appURLs.prefix(12) {
                    let appName = appURL.deletingPathExtension().lastPathComponent
                    let mi = NSMenuItem(title: appName, action: #selector(ctxOpenWithApp(_:)), keyEquivalent: "")
                    mi.target = self
                    mi.representedObject = appURL
                    let icon = NSWorkspace.shared.icon(forFile: appURL.path)
                    icon.size = NSSize(width: 16, height: 16)
                    mi.image = icon
                    openSub.addItem(mi)
                }
                openWithParent.submenu = openSub
                menu.addItem(openWithParent)
            }
        }

        menu.addItem(.separator())

        // 5. View & Inspection Tools (Flip H/V, Loupe, Slideshow, Quick Preview toggle)
        menu.addItem(makeItem(
            l10n.t("preview.flipHorizontal"),
            symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right",
            action: #selector(ctxToggleFlipH(_:)),
            state: store.previewFlipHorizontal ? .on : .off
        ))
        menu.addItem(makeItem(
            l10n.t("preview.flipVertical"),
            symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down",
            action: #selector(ctxToggleFlipV(_:)),
            state: store.previewFlipVertical ? .on : .off
        ))
        menu.addItem(makeItem(
            l10n.t("preview.loupe"),
            symbol: "magnifyingglass.circle",
            action: #selector(ctxToggleLoupe(_:)),
            state: store.previewLoupeActive ? .on : .off
        ))
        menu.addItem(makeItem(
            store.isSlideshowRunning ? l10n.t("slideshow.stop") : l10n.t("slideshow.start"),
            symbol: store.isSlideshowRunning ? "stop.circle" : "play.rectangle",
            action: #selector(ctxToggleSlideshow(_:)),
            enabled: store.filteredItems.count > 1
        ))

        menu.addItem(.separator())

        // 6. Studio Actions (Retouch, Crop, Canvas, Compare)
        menu.addItem(makeItem(l10n.t("browser.context.retouchStudio"), symbol: "wand.and.stars", action: #selector(ctxOpenRetouch(_:))))
        menu.addItem(makeItem(l10n.t("browser.context.cropSaveAs"), symbol: "crop", action: #selector(ctxOpenCrop(_:))))
        menu.addItem(makeItem(l10n.t("browser.context.sendToCanvas"), symbol: "rectangle.stack.badge.plus", action: #selector(ctxSendToCanvas(_:))))
        menu.addItem(makeItem(l10n.t("browser.context.setCompareLeft"), symbol: "rectangle.lefthalf.filled", action: #selector(ctxSetCompareLeft(_:))))
        menu.addItem(makeItem(l10n.t("browser.context.setCompareRight"), symbol: "rectangle.righthalf.filled", action: #selector(ctxSetCompareRight(_:))))

        menu.addItem(.separator())

        // 7. File Operations (Rename, Set Wallpaper, Reveal in Finder, Move to Trash)
        menu.addItem(makeItem(l10n.t("context.rename"), symbol: "pencil", action: #selector(ctxRename(_:)), enabled: !item.source.isArchiveEntry))
        menu.addItem(makeItem(l10n.t("context.setWallpaper"), symbol: "display", action: #selector(ctxSetWallpaper(_:))))
        menu.addItem(makeItem(l10n.t("browser.context.revealInFinder"), symbol: "arrow.up.forward.square", action: #selector(ctxRevealInFinder(_:))))
        menu.addItem(makeItem(l10n.t("browser.context.moveToTrash"), symbol: "trash", action: #selector(ctxMoveToTrash(_:)), enabled: !item.source.isArchiveEntry))

        return menu
    }

    @objc private func ctxCopyImage(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        store?.copyImageBitmap(for: item)
    }

    @objc private func ctxCopyFile(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        store?.copyFileReference(for: item)
    }

    @objc private func ctxCopyPath(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        store?.copyFilePath(for: item)
    }

    @objc private func ctxCopySubject(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        store?.copySubjectCutout(for: item)
    }

    @objc private func ctxExportSubjectPNG(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        store?.exportSubjectCutoutPNG(for: item)
    }

    @objc private func ctxCopyOCRText(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        store?.copyRecognizedTextOCR(for: item)
    }

    @objc private func ctxQuickConvert(_ sender: NSMenuItem) {
        guard let item = currentItem,
              let raw = sender.representedObject as? String,
              let fmt = ImageExportFormat(rawValue: raw) else { return }
        store?.quickConvertItem(item, to: fmt, promptSaveAs: false)
    }

    @objc private func ctxConvertSaveAs(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        store?.quickConvertItem(item, to: .png, promptSaveAs: true)
    }

    @objc private func ctxStripMetadata(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        store?.stripMetadataForItem(item)
    }

    @objc private func ctxExportAnimationFrame(_ sender: NSMenuItem) {
        guard let item = currentItem, let seq = animatedSequence, !seq.frames.isEmpty else { return }
        let idx = min(max(animatedFrameIndex, 0), seq.frames.count - 1)
        store?.exportAnimationFrame(for: item, frameIndex: idx, image: seq.frames[idx].image)
    }

    @objc private func ctxShowSharePicker(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        var shareItems: [Any] = []
        if let fileURL = item.source.fileURL {
            shareItems.append(fileURL)
        } else if let cg = cgImage {
            shareItems.append(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
        }
        guard !shareItems.isEmpty else { return }
        let picker = NSSharingServicePicker(items: shareItems)
        picker.delegate = self
        let anchor = CGRect(x: lastContextClickPoint.x, y: lastContextClickPoint.y, width: 2, height: 2)
        picker.show(relativeTo: anchor, of: self, preferredEdge: .minY)
    }

    @objc private func ctxOpenWithApp(_ sender: NSMenuItem) {
        guard let item = currentItem, let appURL = sender.representedObject as? URL else { return }
        store?.openItem(item, withApplicationAt: appURL)
    }

    @objc private func ctxToggleFlipH(_ sender: NSMenuItem) {
        store?.togglePreviewFlipHorizontal()
    }

    @objc private func ctxToggleFlipV(_ sender: NSMenuItem) {
        store?.togglePreviewFlipVertical()
    }

    @objc private func ctxToggleLoupe(_ sender: NSMenuItem) {
        store?.togglePreviewLoupe()
    }

    @objc private func ctxToggleSlideshow(_ sender: NSMenuItem) {
        store?.toggleSlideshow()
    }

    @objc private func ctxOpenRetouch(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        store?.openRetouchSheet(for: item)
    }

    @objc private func ctxOpenCrop(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        store?.openCropSheet(for: item)
    }

    @objc private func ctxSendToCanvas(_ sender: NSMenuItem) {
        guard let item = currentItem, let store else { return }
        store.addMediaItemsToCanvas([item], switchToCanvas: false, showFeedback: true, autoFit: store.board.items.isEmpty)
    }

    @objc private func ctxSetCompareLeft(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        store?.setCompareLeft(item)
    }

    @objc private func ctxSetCompareRight(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        store?.setCompareRight(item)
    }

    @objc private func ctxRename(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        store?.openRenameSheet(for: item)
    }

    @objc private func ctxSetWallpaper(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        store?.setAsDesktopWallpaper(item)
    }

    @objc private func ctxRevealInFinder(_ sender: NSMenuItem) {
        guard let item = currentItem else { return }
        store?.revealInFinder(item)
    }

    @objc private func ctxMoveToTrash(_ sender: NSMenuItem) {
        guard let item = currentItem, let store else { return }
        if !store.selectedItemIDs.contains(item.id) {
            store.selectItem(item, mode: .replace)
        }
        store.recycleSelectedToTrash()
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
