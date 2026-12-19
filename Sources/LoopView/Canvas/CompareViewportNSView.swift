import AppKit
import CoreGraphics
import Foundation

/// Native AppKit dual-image comparison viewport supporting Side-by-Side (with optional synchronized
/// zoom & pan) and Split Curtain Slider modes, with full Magic Trackpad gestures, grayscale toggle,
/// live eyedropper sampling, and double-click 100% / Fit toggling.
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

    // MARK: - State

    public weak var store: AppStore?

    private var leftItemID: String?
    private var rightItemID: String?
    private var lastContainerPath: String?
    private var leftCGImage: CGImage?
    private var rightCGImage: CGImage?
    private var leftGrayCGImage: CGImage?
    private var rightGrayCGImage: CGImage?
    private var leftLoadTask: Task<Void, Never>?
    private var rightLoadTask: Task<Void, Never>?

    private var leftCamera = PaneCamera()
    private var rightCamera = PaneCamera()
    private var curtainFraction: CGFloat = 0.5
    private var lastResetTrigger: Int = 0
    private var isSyncingCurtainToStore: Bool = false

    private var dragMode: DragMode = .none
    private var isSpacePressed: Bool = false
    private var hoverPoint: CGPoint?
    private var trackingAreaRef: NSTrackingArea?
    private var languageObserver: NSObjectProtocol?

    private let minZoomMult: CGFloat = 0.25
    private let maxZoomMult: CGFloat = 32.0
    private let curtainHitHalfWidth: CGFloat = 14.0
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
        leftLoadTask?.cancel()
        rightLoadTask?.cancel()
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

    public func syncFromStore(_ store: AppStore) {
        self.store = store

        let newContainerPath = store.currentContainerURL?.standardizedFileURL.path
        let containerChanged = (newContainerPath != lastContainerPath)
        lastContainerPath = newContainerPath

        let leftChanged = (store.compareLeftItem?.id != leftItemID)
        if leftChanged {
            leftItemID = store.compareLeftItem?.id
            loadImage(for: store.compareLeftItem, isLeft: true)
        }

        let rightChanged = (store.compareRightItem?.id != rightItemID)
        if rightChanged {
            rightItemID = store.compareRightItem?.id
            loadImage(for: store.compareRightItem, isLeft: false)
        }

        if (leftChanged && rightChanged) || (containerChanged && (leftChanged || rightChanged)) {
            resetView(deferStoreSync: true)
        }

        if !isSyncingCurtainToStore {
            let clamped = CGFloat(min(max(store.compareCurtainPosition, 0.03), 0.97))
            if abs(clamped - curtainFraction) > 0.002 {
                curtainFraction = clamped
            }
        }

        if store.compareResetViewTrigger != lastResetTrigger {
            lastResetTrigger = store.compareResetViewTrigger
            resetView(deferStoreSync: true)
        }

        // If grayscale just turned on and cached grayscale is missing, generate lazily
        if store.isGrayscalePreview {
            ensureGrayscaleCache(isLeft: true)
            ensureGrayscaleCache(isLeft: false)
        }

        updateCursor()
        needsDisplay = true
    }

    private func loadImage(for item: MediaItem?, isLeft: Bool) {
        if isLeft {
            leftLoadTask?.cancel()
            leftCGImage = nil
            leftGrayCGImage = nil
        } else {
            rightLoadTask?.cancel()
            rightCGImage = nil
            rightGrayCGImage = nil
        }

        guard let item else {
            needsDisplay = true
            return
        }

        let loader = store?.imageLoader ?? ImageLoaderService.shared
        let source = item.source
        let targetID = item.id
        let needGray = store?.isGrayscalePreview ?? false

        let task = Task { [weak self] in
            // Fast preview first, then full resolution
            if let quick = await loader.loadCGImage(for: source, maxPixelSize: 1280) {
                guard !Task.isCancelled else { return }
                let quickGray: CGImage? = needGray
                    ? await Task.detached(priority: .userInitiated) { loader.makeGrayscaleImage(from: quick) }.value
                    : nil
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if isLeft, self.leftItemID == targetID, self.leftCGImage == nil {
                        self.leftCGImage = quick
                        if let quickGray { self.leftGrayCGImage = quickGray }
                        self.needsDisplay = true
                    } else if !isLeft, self.rightItemID == targetID, self.rightCGImage == nil {
                        self.rightCGImage = quick
                        if let quickGray { self.rightGrayCGImage = quickGray }
                        self.needsDisplay = true
                    }
                }
            }

            guard let full = await loader.loadCGImage(for: source, maxPixelSize: nil) else { return }
            guard !Task.isCancelled else { return }

            let fullGray: CGImage? = needGray
                ? await Task.detached(priority: .userInitiated) { loader.makeGrayscaleImage(from: full) }.value
                : nil

            await MainActor.run { [weak self] in
                guard let self else { return }
                if isLeft, self.leftItemID == targetID {
                    self.leftCGImage = full
                    self.leftGrayCGImage = fullGray
                    self.needsDisplay = true
                } else if !isLeft, self.rightItemID == targetID {
                    self.rightCGImage = full
                    self.rightGrayCGImage = fullGray
                    self.needsDisplay = true
                }
            }
        }

        if isLeft {
            leftLoadTask = task
        } else {
            rightLoadTask = task
        }
    }

    private func ensureGrayscaleCache(isLeft: Bool) {
        let loader = store?.imageLoader ?? ImageLoaderService.shared
        if isLeft {
            guard let src = leftCGImage, leftGrayCGImage == nil else { return }
            let targetID = leftItemID
            Task.detached(priority: .userInitiated) {
                let gray = loader.makeGrayscaleImage(from: src)
                await MainActor.run { [weak self] in
                    guard let self, self.leftItemID == targetID else { return }
                    self.leftGrayCGImage = gray
                    self.needsDisplay = true
                }
            }
        } else {
            guard let src = rightCGImage, rightGrayCGImage == nil else { return }
            let targetID = rightItemID
            Task.detached(priority: .userInitiated) {
                let gray = loader.makeGrayscaleImage(from: src)
                await MainActor.run { [weak self] in
                    guard let self, self.rightItemID == targetID else { return }
                    self.rightGrayCGImage = gray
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

    // MARK: - Camera Manipulation

    private func resetView(deferStoreSync: Bool = false) {
        leftCamera = PaneCamera()
        rightCamera = PaneCamera()
        syncZoomPercentToStore(deferToNextRunLoop: deferStoreSync)
        needsDisplay = true
    }

    private func applyZoom(factor: CGFloat, at viewPoint: CGPoint) {
        guard factor.isFinite, factor > 0 else { return }

        if isSynced {
            let pane = isPointInLeftPane(viewPoint) ? leftPaneRect() : rightPaneRect()
            zoomCamera(&leftCamera, in: pane, at: viewPoint, factor: factor)
            rightCamera = leftCamera
        } else if isPointInLeftPane(viewPoint) {
            zoomCamera(&leftCamera, in: leftPaneRect(), at: viewPoint, factor: factor)
        } else {
            zoomCamera(&rightCamera, in: rightPaneRect(), at: viewPoint, factor: factor)
        }

        syncZoomPercentToStore()
        needsDisplay = true
    }

    private func zoomCamera(_ camera: inout PaneCamera, in pane: CGRect, at viewPoint: CGPoint, factor: CGFloat) {
        let oldZoom = camera.zoomMultiplier
        let newZoom = min(max(oldZoom * factor, minZoomMult), maxZoomMult)
        let ratio = newZoom / max(oldZoom, 0.0001)

        // Anchor zoom around cursor position relative to pane center
        let relX = viewPoint.x - pane.midX
        let relY = viewPoint.y - pane.midY
        camera.pan.x = relX - (relX - camera.pan.x) * ratio
        camera.pan.y = relY - (relY - camera.pan.y) * ratio
        camera.zoomMultiplier = newZoom

        if abs(newZoom - 1.0) < 0.01 && factor < 1.0 {
            camera.pan.x *= 0.85
            camera.pan.y *= 0.85
        }
    }

    private func applyPan(dx: CGFloat, dy: CGFloat, at viewPoint: CGPoint) {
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
        let activeCamera = targetLeft ? leftCamera : rightCamera

        if abs(activeCamera.zoomMultiplier - 1.0) > 0.08 {
            if isSynced {
                leftCamera = PaneCamera()
                rightCamera = PaneCamera()
            } else if targetLeft {
                leftCamera = PaneCamera()
            } else {
                rightCamera = PaneCamera()
            }
        } else if let img = refImage {
            let backingScale = window?.backingScaleFactor ?? 2.0
            let fitS = fitScale(for: img, in: pane)
            // 100% actual pixels in points = 1.0 / backingScale; fallback to 2.5x if already >= 100%
            let actualPixelScale = 1.0 / max(backingScale, 1.0)
            let desiredMult = max(actualPixelScale / max(fitS, 0.001), 2.2)
            let clampedTarget = min(desiredMult, maxZoomMult)
            let factor = clampedTarget / max(activeCamera.zoomMultiplier, 0.001)
            applyZoom(factor: factor, at: viewPoint)
            return
        }

        syncZoomPercentToStore()
        needsDisplay = true
    }

    private func syncZoomPercentToStore(deferToNextRunLoop: Bool = false) {
        guard let store else { return }
        let pct = max(Int((leftCamera.zoomMultiplier * 100.0).rounded()), 1)
        guard store.compareZoomPercent != pct else { return }
        if deferToNextRunLoop {
            DispatchQueue.main.async { [weak store] in
                if let store, store.compareZoomPercent != pct {
                    store.compareZoomPercent = pct
                }
            }
        } else {
            store.compareZoomPercent = pct
        }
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
                in: lPane,
                clipRect: lPane,
                camera: leftCamera,
                context: ctx,
                isDark: isDark
            )
            drawPane(
                image: rightRenderImg,
                in: rPane,
                clipRect: rPane,
                camera: isSynced ? leftCamera : rightCamera,
                context: ctx,
                isDark: isDark
            )

            // Center studio hairline divider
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

            // L & R badges
            drawSlotBadge(isLeft: true, in: lPane, isDark: isDark)
            drawSlotBadge(isLeft: false, in: rPane, isDark: isDark)

        case .splitCurtain:
            let cx = curtainX()
            let leftClip = CGRect(x: 0, y: 0, width: cx, height: bounds.height)
            let rightClip = CGRect(x: cx, y: 0, width: max(bounds.width - cx, 0), height: bounds.height)

            drawPane(
                image: leftRenderImg,
                in: bounds,
                clipRect: leftClip,
                camera: leftCamera,
                context: ctx,
                isDark: isDark
            )
            drawPane(
                image: rightRenderImg,
                in: bounds,
                clipRect: rightClip,
                camera: leftCamera,
                context: ctx,
                isDark: isDark
            )

            // Split Curtain Divider Line & Handle
            drawCurtainHandle(atX: cx, in: ctx)

            // L & R badges pinned to top-left and top-right
            drawSlotBadge(isLeft: true, in: bounds, isDark: isDark)
            drawSlotBadge(isLeft: false, in: bounds, isDark: isDark)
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

    private func drawPane(
        image: CGImage?,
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
            let quality: CGInterpolationQuality = camera.zoomMultiplier >= 3.5 ? .none : .high
            CanvasDrawingHelpers.drawFlippedCGImage(
                image,
                in: rect,
                context: ctx,
                interpolation: quality
            )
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

        // Drop shadow for line legibility over bright images
        ctx.setShadow(
            offset: .zero,
            blur: 6,
            color: NSColor.black.withAlphaComponent(0.65).cgColor
        )
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.92).cgColor)
        ctx.setLineWidth(1.8)
        ctx.move(to: CGPoint(x: alignedX, y: 0))
        ctx.addLine(to: CGPoint(x: alignedX, y: bounds.height))
        ctx.strokePath()

        // Circular center grab knob
        let knobRadius: CGFloat = 17
        let knobRect = CGRect(
            x: alignedX - knobRadius,
            y: bounds.midY - knobRadius,
            width: knobRadius * 2,
            height: knobRadius * 2
        )
        ctx.setFillColor(NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.14, alpha: 0.92).cgColor)
        ctx.fillEllipse(in: knobRect)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.88).cgColor)
        ctx.setLineWidth(1.6)
        ctx.strokeEllipse(in: knobRect)
        ctx.restoreGState()

        // Crisp left/right chevron SF symbol inside knob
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
        applyZoom(factor: exp(event.magnification * sign), at: cursor)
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

        // Split Curtain drag handle hit test
        if layoutMode == .splitCurtain && abs(pt.x - curtainX()) <= curtainHitHalfWidth && !isSpacePressed {
            dragMode = .curtain
            updateCursor()
            return
        }

        // Multi-click safety: even clicks (2, 4, ...) toggle 100%/Fit; odd >= 3 safely absorbed
        if event.clickCount >= 2 {
            if event.clickCount % 2 == 0 {
                toggle100PercentOrFit(at: pt)
            }
            return
        }

        // Left-drag pans viewport (with 4pt hysteresis)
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
            let nextFraction = min(max(pt.x / max(bounds.width, 1), 0.03), 0.97)
            curtainFraction = nextFraction
            isSyncingCurtainToStore = true
            store?.compareCurtainPosition = Double(nextFraction)
            isSyncingCurtainToStore = false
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

    // MARK: - Keyboard

    public override func keyDown(with event: NSEvent) {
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
        if let chars = event.charactersIgnoringModifiers?.lowercased(),
           event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
            switch chars {
            case "f", "0":
                resetView()
                return
            default:
                break
            }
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
