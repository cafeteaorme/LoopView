import AppKit
import CoreGraphics
import Foundation

/// Native AppKit single-image viewer for Browser mode.
/// - Fit-to-window by default
/// - Pinch-to-zoom anchored to cursor
/// - Two-finger scroll pans smoothly when zoomed in; when at Fit-to-window, horizontal two-finger swipe flips prev/next image
/// - External mouse wheel zooms anchored to cursor (or pans with Shift)
/// - Double-click toggles 100% actual pixels vs Fit
/// - Supports studio Grayscale preview and live Eyedropper color sampling
@MainActor
public final class SingleImageNSView: NSView {
    // MARK: - State

    public weak var store: AppStore?
    private var currentItemID: String?
    private var cgImage: CGImage?
    private var grayCGImage: CGImage?
    private var loadTask: Task<Void, Never>?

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

    private var isPanning: Bool = false
    private var panStartPoint: CGPoint = .zero
    private var panDidExceedThreshold: Bool = false
    private var lastDragPoint: CGPoint = .zero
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
        window?.acceptsMouseMovedEvents = true
    }

    // MARK: - Sync from AppStore

    public func syncFromStore(_ store: AppStore, item: MediaItem?) {
        self.store = store

        if item?.id != currentItemID {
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
        }

        if store.isGrayscalePreview {
            ensureGrayscaleCache()
        }

        updateCursor()
        needsDisplay = true
    }

    private func loadImage(for item: MediaItem?) {
        loadTask?.cancel()
        cgImage = nil
        grayCGImage = nil

        guard let item else {
            needsDisplay = true
            return
        }

        let loader = store?.imageLoader ?? ImageLoaderService.shared
        let source = item.source
        let targetID = item.id
        let needGray = store?.isGrayscalePreview ?? false

        loadTask = Task { [weak self] in
            // Quick preview first for snappy browsing
            if let quick = await loader.loadCGImage(for: source, maxPixelSize: 1280) {
                guard !Task.isCancelled else { return }
                let quickGray: CGImage? = needGray
                    ? await Task.detached(priority: .userInitiated) { loader.makeGrayscaleImage(from: quick) }.value
                    : nil
                await MainActor.run { [weak self] in
                    guard let self, self.currentItemID == targetID, self.cgImage == nil else { return }
                    self.cgImage = quick
                    self.grayCGImage = quickGray
                    self.needsDisplay = true
                }
            }

            // Full-resolution decode
            guard let full = await loader.loadCGImage(for: source, maxPixelSize: nil) else { return }
            guard !Task.isCancelled else { return }

            let fullGray: CGImage? = needGray
                ? await Task.detached(priority: .userInitiated) { loader.makeGrayscaleImage(from: full) }.value
                : nil

            await MainActor.run { [weak self] in
                guard let self, self.currentItemID == targetID else { return }
                self.cgImage = full
                self.grayCGImage = fullGray
                self.needsDisplay = true
            }
        }
    }

    private func ensureGrayscaleCache() {
        guard let src = cgImage, grayCGImage == nil else { return }
        let loader = store?.imageLoader ?? ImageLoaderService.shared
        let targetID = currentItemID
        Task.detached(priority: .userInitiated) {
            let gray = loader.makeGrayscaleImage(from: src)
            await MainActor.run { [weak self] in
                guard let self, self.currentItemID == targetID else { return }
                self.grayCGImage = gray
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

    private func resetToFit() {
        zoomMultiplier = 1.0
        pan = .zero
        previewRotationDegrees = 0.0
        rawPreviewRotationDegrees = 0.0
        lastRotateSnappedCardinal = nil
        isRotatingPreview = false
        activeRotateHUDDegrees = nil
        activeRotateHUDIsSnapped = false
        needsDisplay = true
    }

    private func applyZoom(factor: CGFloat, at viewPoint: CGPoint) {
        guard factor.isFinite, factor > 0 else { return }
        let oldZoom = zoomMultiplier
        let newZoom = min(max(oldZoom * factor, minZoomMult), maxZoomMult)
        let ratio = newZoom / max(oldZoom, 0.0001)

        let relX = viewPoint.x - bounds.midX
        let relY = viewPoint.y - bounds.midY
        pan.x = relX - (relX - pan.x) * ratio
        pan.y = relY - (relY - pan.y) * ratio
        zoomMultiplier = newZoom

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
        guard let image = cgImage else { return }
        let scale = fitScale(for: image) * zoomMultiplier
        let drawnW = CGFloat(image.width) * scale
        let drawnH = CGFloat(image.height) * scale
        let maxOffsetX = max((drawnW - bounds.width) * 0.5 + 48, 0)
        let maxOffsetY = max((drawnH - bounds.height) * 0.5 + 48, 0)
        pan.x = min(max(pan.x, -maxOffsetX), maxOffsetX)
        pan.y = min(max(pan.y, -maxOffsetY), maxOffsetY)
    }

    private func toggle100PercentOrFit(at viewPoint: CGPoint) {
        if !isFitted {
            resetToFit()
            return
        }
        guard let image = cgImage else { return }
        let backingScale = window?.backingScaleFactor ?? 2.0
        let fitS = fitScale(for: image)
        let actualPixelScale = 1.0 / max(backingScale, 1.0)
        let targetMult = max(actualPixelScale / max(fitS, 0.001), 2.2)
        let factor = min(targetMult, maxZoomMult) / max(zoomMultiplier, 0.001)
        applyZoom(factor: factor, at: viewPoint)
    }

    // MARK: - Eyedropper Sampling

    private func sampleColor(at viewPoint: CGPoint) {
        guard let store, store.isColorPickerActive, let cg = cgImage else { return }
        let drawRect = imageDrawRect(for: cg)
        guard drawRect.width > 0, drawRect.height > 0 else { return }

        // Inverse-rotate cursor relative to drawRect center when preview is rotated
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
        if let picked = store.imageLoader.sampleColor(in: cg, atNormalizedPoint: normPt) {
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
            let quality: CGInterpolationQuality = zoomMultiplier >= 3.5 ? .none : .high

            // Subtle shadow framing image (rotated with preview)
            ctx.saveGState()
            ctx.translateBy(x: drawRect.midX, y: drawRect.midY)
            if previewRotationDegrees != 0 {
                ctx.rotate(by: CGFloat(previewRotationDegrees * .pi / 180.0))
            }
            let localShadowRect = CGRect(
                x: -drawRect.width * 0.5,
                y: -drawRect.height * 0.5,
                width: drawRect.width,
                height: drawRect.height
            )
            ctx.setShadow(
                offset: CGSize(width: 0, height: 6),
                blur: 18,
                color: NSColor.black.withAlphaComponent(isDark ? 0.45 : 0.16).cgColor
            )
            ctx.setFillColor(
                isDark
                    ? NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.14, alpha: 1.0).cgColor
                    : NSColor.white.cgColor
            )
            ctx.fill(localShadowRect)
            ctx.restoreGState()

            CanvasDrawingHelpers.drawFlippedCGImage(
                renderImg,
                in: drawRect,
                context: ctx,
                rotationDegrees: previewRotationDegrees,
                interpolation: quality
            )

            // Live rotation HUD badge during two-finger rotate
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

            // Subtle zoom pill when zoomed in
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
        } else {
            CanvasDrawingHelpers.drawEmptyState(
                in: bounds,
                symbolName: "photo",
                title: L10n.shared.t("browser.preview.selectHint"),
                subtitle: nil,
                isDark: isDark
            )
        }

        // Eyedropper HUD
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
                // At Fit-to-window: horizontal two-finger swipe flips prev/next image cleanly (once per gesture)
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
                // Zoomed in: smooth two-finger inertial pan
                pan.x += event.scrollingDeltaX
                pan.y += event.scrollingDeltaY
                clampPan()
                needsDisplay = true
            }
        } else {
            // External mouse wheel: cursor-anchored smooth zoom (Shift+wheel pans)
            if event.modifierFlags.contains(.shift) && !isFitted {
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

        // Multi-click safety: even counts toggle 100%/Fit; odd >= 3 safely absorbed
        if event.clickCount >= 2 {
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
            updateCursor()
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

        guard isPanning else { return }
        if !panDidExceedThreshold {
            guard hypot(pt.x - panStartPoint.x, pt.y - panStartPoint.y) >= dragHysteresisPt else { return }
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
        updateCursor()
    }

    // MARK: - Keyboard

    public override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if event.keyCode == 53, store?.isColorPickerActive == true {
            store?.toggleColorPicker()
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
