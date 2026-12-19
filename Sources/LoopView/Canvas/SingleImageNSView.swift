import AppKit
import CoreGraphics
import Foundation

/// Native AppKit single-image viewer for Browser mode.
/// - Fit-to-window by default with zero-blur GPU-friendly studio framing & non-blocking loading spinner
/// - Native `NSDraggingSource` when fitted: drag single or multi-selected image directly to Canvas Drop Dock / Canvas tab / Canvas view / Finder
/// - Pinch-to-zoom anchored to cursor; on-demand full-res decode when zoomed in
/// - Two-finger scroll pans smoothly when zoomed; when fitted, horizontal two-finger swipe flips prev/next
/// - Two-finger temporary preview rotate with ±3° 90° magnetic snap
/// - Double-click toggles 100% actual pixels vs Fit; zero system beeps; grayscale & live eyedropper
@MainActor
public final class SingleImageNSView: NSView, NSDraggingSource {
    private struct ZoomPanAnimation {
        let startZoom: CGFloat
        let targetZoom: CGFloat
        let startPan: CGPoint
        let targetPan: CGPoint
        let startTime: CFTimeInterval
        let duration: CFTimeInterval
    }

    // MARK: - State

    public weak var store: AppStore?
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
    /// Temporary two-finger preview rotation (resets on next/prev image or Fit reset).
    private var previewRotationDegrees: Double = 0.0
    private var rawPreviewRotationDegrees: Double = 0.0
    private var lastRotateSnappedCardinal: Int?
    private var isRotatingPreview: Bool = false
    private var activeRotateHUDDegrees: Double?
    private var activeRotateHUDIsSnapped: Bool = false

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

    // Non-blocking loading spinner & smooth 200ms double-click zoom animation
    private var spinnerTimer: Timer?
    private var spinnerPhase: CGFloat = 0
    private var zoomAnimation: ZoomPanAnimation?
    private var zoomAnimationTimer: Timer?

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
    private let zoomAnimationDuration: CFTimeInterval = 0.20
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
        zoomAnimationTimer?.invalidate()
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
            cancelZoomAnimation()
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
            cancelZoomAnimation()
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

    // MARK: - Sync from AppStore (Strict Dirty Check)

    public func syncFromStore(_ store: AppStore, item: MediaItem?) {
        self.store = store
        var dirty = false

        if item?.id != currentItemID {
            cancelZoomAnimation()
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
            dirty = true
        } else {
            currentItem = item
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

        // Decode crisp screen-sized image (<= 2048px) when fitted; upgrade to full-res lazily on zoom!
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

    private func fitScale(for image: CGImage, inset: CGFloat = 18) -> CGFloat {
        let availW = max(bounds.width - inset * 2, 20)
        let availH = max(bounds.height - inset * 2, 20)
        let imgW = max(CGFloat(image.width), 1)
        let imgH = max(CGFloat(image.height), 1)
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

    // MARK: - Smooth 200ms Cursor-Anchored Zoom Animation

    private func cancelZoomAnimation() {
        zoomAnimation = nil
        zoomAnimationTimer?.invalidate()
        zoomAnimationTimer = nil
    }

    private func animateZoomAndPan(toZoom targetZoom: CGFloat, toPan targetPan: CGPoint, animated: Bool) {
        let shouldAnimate = animated && (store?.animationsEnabled ?? true) && bounds.width > 20 && bounds.height > 20
        guard shouldAnimate else {
            cancelZoomAnimation()
            zoomMultiplier = targetZoom
            pan = targetPan
            if targetZoom > 1.35 {
                upgradeToFullResolutionIfNeeded()
            }
            needsDisplay = true
            return
        }

        if targetZoom > 1.35 {
            upgradeToFullResolutionIfNeeded()
        }

        zoomAnimation = ZoomPanAnimation(
            startZoom: max(zoomMultiplier, 0.01),
            targetZoom: max(targetZoom, 0.01),
            startPan: pan,
            targetPan: targetPan,
            startTime: CACurrentMediaTime(),
            duration: zoomAnimationDuration
        )
        if zoomAnimationTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.stepZoomAnimation()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            zoomAnimationTimer = timer
        }
    }

    private func stepZoomAnimation() {
        guard let anim = zoomAnimation else {
            cancelZoomAnimation()
            return
        }
        let rawT = (CACurrentMediaTime() - anim.startTime) / max(anim.duration, 0.001)
        if rawT >= 1.0 {
            zoomMultiplier = anim.targetZoom
            pan = anim.targetPan
            cancelZoomAnimation()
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

    private func resetToFit(animated: Bool = true) {
        previewRotationDegrees = 0.0
        rawPreviewRotationDegrees = 0.0
        lastRotateSnappedCardinal = nil
        isRotatingPreview = false
        activeRotateHUDDegrees = nil
        activeRotateHUDIsSnapped = false
        animateZoomAndPan(toZoom: 1.0, toPan: .zero, animated: animated)
    }

    private func applyZoom(factor: CGFloat, at viewPoint: CGPoint) {
        guard factor.isFinite, factor > 0 else { return }
        cancelZoomAnimation()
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
        needsDisplay = true
    }

    private func clampPan() {
        pan = clampedPan(pan, forZoom: zoomMultiplier)
    }

    private func toggle100PercentOrFit(at viewPoint: CGPoint) {
        let effectiveZoom = zoomAnimation?.targetZoom ?? zoomMultiplier
        if effectiveZoom > 1.02 {
            resetToFit(animated: true)
            return
        }
        guard let image = cgImage else { return }
        let backingScale = window?.backingScaleFactor ?? 2.0
        let fitS = fitScale(for: image)
        let actualPixelScale = 1.0 / max(backingScale, 1.0)
        let targetZoom = min(max(actualPixelScale / max(fitS, 0.001), 2.2), maxZoomMult)

        let ratio = targetZoom / max(zoomMultiplier, 0.001)
        let relX = viewPoint.x - bounds.midX
        let relY = viewPoint.y - bounds.midY
        let rawTargetPan = CGPoint(
            x: relX - (relX - pan.x) * ratio,
            y: relY - (relY - pan.y) * ratio
        )
        let finalPan = clampedPan(rawTargetPan, forZoom: targetZoom)
        animateZoomAndPan(toZoom: targetZoom, toPan: finalPan, animated: true)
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

            // Zero-blur GPU-friendly studio framing (no expensive CPU Gaussian blur)
            CanvasDrawingHelpers.drawStudioFrameBackdrop(
                in: drawRect,
                context: ctx,
                isDark: isDark,
                rotationDegrees: previewRotationDegrees
            )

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
                    at: CGPoint(x: max((bounds.width - badgeW) * 0.5, 16), y: 16),
                    accentColor: accent,
                    isDark: isDark
                )
            }

            if !isFitted {
                let backingScale = window?.backingScaleFactor ?? 2.0
                let actualPct = Int((fitScale(for: renderImg) * zoomMultiplier * backingScale * 100.0).rounded())
                let label = "\(max(actualPct, 1))%"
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
        let preset = store?.settings.gesturePreset ?? .macNative
        let invert = store?.settings.invertZoom ?? false
        let isTrackpad = event.hasPreciseScrollingDeltas
        let cursor = convert(event.locationInWindow, from: nil)

        if isTrackpad {
            if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
                let sign: CGFloat = invert ? -1.0 : 1.0
                applyZoom(factor: exp(event.scrollingDeltaY * 0.008 * sign), at: cursor)
                return
            }

            if preset == .classicWheel && !event.modifierFlags.contains(.shift) {
                let sign: CGFloat = invert ? -1.0 : 1.0
                let clamped = min(max(event.scrollingDeltaY * 0.45, -40), 40)
                applyZoom(factor: exp(clamped * 0.02 * sign), at: cursor)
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
                cancelZoomAnimation()
                pan.x += event.scrollingDeltaX
                pan.y += event.scrollingDeltaY
                clampPan()
                needsDisplay = true
            }
        } else {
            if event.modifierFlags.contains(.shift) && !isFitted {
                cancelZoomAnimation()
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
        let invert = store?.settings.invertZoom ?? false
        let sign: CGFloat = invert ? -1.0 : 1.0
        let cursor = convert(event.locationInWindow, from: nil)
        applyZoom(factor: exp(event.magnification * sign), at: cursor)
    }

    public override func rotate(with event: NSEvent) {
        guard store?.settings.enableTwoFingerRotate == true, cgImage != nil else { return }

        if event.phase == .began || !isRotatingPreview {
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
        // Center dragFrame strictly on current cursor `pt` matching `dragEvent` -> 0px cursor offset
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

        if event.clickCount >= 2 {
            dragOutStartEvent = nil
            didStartDragSession = false
            if event.clickCount % 2 == 0 {
                toggle100PercentOrFit(at: pt)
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
            // Prepare drag-to-Canvas / Dock / Finder session (engages after 4pt hysteresis)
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

        // When fitted: drag past 4pt hysteresis starts a native NSDraggingSession using CURRENT event (0px offset)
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
            cancelZoomAnimation()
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

        // Escape: exit Eyedropper -> or collapse expanded full-preview cleanly (never beep!)
        if event.keyCode == 53 {
            if store?.isColorPickerActive == true {
                store?.toggleColorPicker()
            } else if store?.isSinglePreviewExpanded == true {
                store?.isSinglePreviewExpanded = false
            }
            return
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
                resetToFit()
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
