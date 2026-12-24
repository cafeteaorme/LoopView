import AppKit
import CoreGraphics
import SwiftUI

// MARK: - Unified Zoomable Native AppKit Retouch & Magic Eraser Stage

/// High-precision native AppKit viewport for Retouch Studio.
/// Supports 25%–800% cursor-anchored zoom (pinch, wheel, toolbar triggers), Space+drag & trackpad pan,
/// Before/After split curtain at any zoom level, draggable/resizable PNG signature overlay,
/// and zero-flicker offscreen-rasterized Magic Eraser green mask painting (left-drag paint, right-drag unpaint).
public struct RetouchStageViewRepresentable: NSViewRepresentable {
    public var itemID: String
    public var beforeImage: CGImage?
    public var afterImage: CGImage?
    public var isEraserMode: Bool
    public var showSplitCurtain: Bool
    public var isHoldingOriginal: Bool
    public var isInteractionDisabled: Bool

    @Binding public var curtainFraction: CGFloat
    @Binding public var zoomPercent: Int
    public var zoomStepTrigger: (id: Int, factor: CGFloat)
    public var zoomFitTrigger: Int
    public var zoom100Trigger: Int

    // Signature overlay state
    public var signatureImage: CGImage?
    @Binding public var signatureSettings: SignatureOverlaySettings

    // Magic Eraser brush state
    @Binding public var eraserStrokes: [EraserStroke]
    /// Brush diameter in constant screen points (does NOT grow when zooming in, enabling fine detail retouching).
    public var brushSizePoints: CGFloat
    public var isBrushRemoveMode: Bool
    public var onStrokeCommitted: () -> Void

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> RetouchStageNSView {
        let view = RetouchStageNSView()
        view.coordinator = context.coordinator
        sync(view, context: context)
        return view
    }

    public func updateNSView(_ nsView: RetouchStageNSView, context: Context) {
        context.coordinator.parent = self
        nsView.coordinator = context.coordinator
        sync(nsView, context: context)
    }

    private func sync(_ view: RetouchStageNSView, context: Context) {
        view.currentItemID = itemID
        view.beforeImage = beforeImage
        view.afterImage = afterImage
        view.isEraserMode = isEraserMode
        view.showSplitCurtain = showSplitCurtain
        view.isHoldingOriginal = isHoldingOriginal
        view.isInteractionDisabled = isInteractionDisabled
        view.curtainFraction = curtainFraction
        view.signatureImage = signatureImage
        view.signatureSettings = signatureSettings
        view.brushSizePoints = brushSizePoints
        view.isBrushRemoveMode = isBrushRemoveMode

        if view.strokes != eraserStrokes && !view.isActivelyDrawingStroke {
            view.strokes = eraserStrokes
            view.rebuildMaskOverlayImage()
        }

        // Handle imperative zoom triggers
        if context.coordinator.lastZoomStepID != zoomStepTrigger.id {
            context.coordinator.lastZoomStepID = zoomStepTrigger.id
            if zoomStepTrigger.id > 0 {
                view.applyZoomFactor(zoomStepTrigger.factor, around: CGPoint(x: view.bounds.midX, y: view.bounds.midY))
            }
        }
        if context.coordinator.lastZoomFitTrigger != zoomFitTrigger {
            context.coordinator.lastZoomFitTrigger = zoomFitTrigger
            if zoomFitTrigger > 0 {
                view.resetToFit()
            }
        }
        if context.coordinator.lastZoom100Trigger != zoom100Trigger {
            context.coordinator.lastZoom100Trigger = zoom100Trigger
            if zoom100Trigger > 0 {
                view.zoomToActualPixels()
            }
        }

        view.needsDisplay = true
    }

    public final class Coordinator {
        var parent: RetouchStageViewRepresentable
        var lastZoomStepID: Int = 0
        var lastZoomFitTrigger: Int = 0
        var lastZoom100Trigger: Int = 0

        init(parent: RetouchStageViewRepresentable) {
            self.parent = parent
        }

        func commitStroke(_ stroke: EraserStroke) {
            DispatchQueue.main.async {
                self.parent.eraserStrokes.append(stroke)
                self.parent.onStrokeCommitted()
            }
        }

        func updateCurtain(_ fraction: CGFloat) {
            DispatchQueue.main.async {
                self.parent.curtainFraction = fraction
            }
        }

        func updateSignature(_ settings: SignatureOverlaySettings) {
            DispatchQueue.main.async {
                self.parent.signatureSettings = settings
            }
        }

        func reportZoomPercent(_ pct: Int) {
            if self.parent.zoomPercent != pct {
                DispatchQueue.main.async {
                    if self.parent.zoomPercent != pct {
                        self.parent.zoomPercent = pct
                    }
                }
            }
        }
    }
}

// MARK: - Native AppKit View Implementation

@MainActor
public final class RetouchStageNSView: NSView {
    weak var coordinator: RetouchStageViewRepresentable.Coordinator?

    var currentItemID: String = "" {
        didSet {
            if !oldValue.isEmpty && oldValue != currentItemID {
                zoomMultiplier = 1.0
                pan = .zero
                activeDragKind = .none
                isSpaceBarHeld = false
                reportZoom()
                needsDisplay = true
            }
        }
    }

    var beforeImage: CGImage? {
        didSet {
            if oldValue !== beforeImage {
                let oldSize = oldValue.map { CGSize(width: $0.width, height: $0.height) }
                let newSize = beforeImage.map { CGSize(width: $0.width, height: $0.height) }
                if oldSize != newSize {
                    zoomMultiplier = 1.0
                    pan = .zero
                    reportZoom()
                }
                needsDisplay = true
            }
        }
    }
    var afterImage: CGImage?
    var isEraserMode: Bool = false {
        didSet {
            if oldValue != isEraserMode {
                activeDragKind = .none
                needsDisplay = true
            }
        }
    }
    var showSplitCurtain: Bool = true
    var isHoldingOriginal: Bool = false
    var isInteractionDisabled: Bool = false
    var curtainFraction: CGFloat = 0.5
    var signatureImage: CGImage?
    var signatureSettings: SignatureOverlaySettings = SignatureOverlaySettings()

    var strokes: [EraserStroke] = []
    var brushSizePoints: CGFloat = 36
    var isBrushRemoveMode: Bool = false
    private(set) var isActivelyDrawingStroke: Bool = false

    // Viewport transform (1.0 = Fit inside bounds with 20pt inset) + 120Hz Apple Spring Physics
    private struct SpringStageState {
        var logZoom: AppleSpring1D
        var panX: AppleSpring1D
        var panY: AppleSpring1D
        var lastTimestamp: CFTimeInterval
        var targetZoom: CGFloat { exp(logZoom.target) }
        var targetPan: CGPoint { CGPoint(x: panX.target, y: panY.target) }
        var isSettled: Bool { logZoom.isSettled && panX.isSettled && panY.isSettled }
    }
    private var zoomMultiplier: CGFloat = 1.0
    private var pan: CGPoint = .zero
    private var rawPinchZoom: CGFloat = 1.0
    private var isPinching: Bool = false
    private var springState: SpringStageState?
    private var springTimer: Timer?
    private let minZoomMult: CGFloat = 0.25
    private let maxZoomMult: CGFloat = 8.0

    // Offscreen green mask overlay (zero beginTransparencyLayer flicker)
    private var cachedMaskOverlay: CGImage?
    private var activeStroke: EraserStroke?

    // Pointer & Drag state
    private enum DragKind {
        case none
        case panViewport
        case curtain
        case signatureMove(startNorm: CGPoint, startViewPt: CGPoint)
        case signatureResize(startPercent: Double, startViewPt: CGPoint)
        case brushStroke
    }
    private var activeDragKind: DragKind = .none
    private var lastPanPoint: CGPoint = .zero
    private var isSpaceBarHeld: Bool = false
    private var hoverPoint: CGPoint?
    private var trackingAreaRef: NSTrackingArea?
    private var windowObservers: [NSObjectProtocol] = []

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        clipsToBounds = true
        layer?.masksToBounds = true
        installStageNotifications()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        clipsToBounds = true
        layer?.masksToBounds = true
        installStageNotifications()
    }

    deinit {
        springTimer?.invalidate()
        for obs in windowObservers {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    private func installStageNotifications() {
        let nc = NotificationCenter.default
        windowObservers.append(
            nc.addObserver(forName: .loopViewRetouchSpacePanChanged, object: nil, queue: .main) { [weak self] note in
                let held = (note.object as? Bool) ?? false
                Task { @MainActor [weak self] in
                    self?.setSpaceBarHeld(held)
                }
            }
        )
        windowObservers.append(
            nc.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] note in
                Task { @MainActor [weak self] in
                    guard let self, (note.object as? NSWindow) === self.window else { return }
                    self.setSpaceBarHeld(false)
                }
            }
        )
    }

    public func setSpaceBarHeld(_ held: Bool) {
        guard isSpaceBarHeld != held else { return }
        isSpaceBarHeld = held
        if held {
            NSCursor.openHand.set()
        } else if case .panViewport = activeDragKind {
            // Keep closedHand until drag releases
        } else {
            NSCursor.arrow.set()
        }
        needsDisplay = true
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        clampPan()
        reportZoom()
        needsDisplay = true
    }

    // MARK: - Coordinate Geometry

    private var activeDisplayImage: CGImage? {
        afterImage ?? beforeImage
    }

    private func fitScale(for img: CGImage) -> CGFloat {
        let inset: CGFloat = 20
        let availW = max(bounds.width - inset * 2, 1)
        let availH = max(bounds.height - inset * 2, 1)
        let iw = max(CGFloat(img.width), 1)
        let ih = max(CGFloat(img.height), 1)
        return min(availW / iw, availH / ih)
    }

    /// Exact rendered rect of the image in view coordinates (flipped top-left origin).
    func imageDrawRect() -> CGRect {
        guard let img = activeDisplayImage, bounds.width > 4, bounds.height > 4 else { return .zero }
        let scale = fitScale(for: img) * zoomMultiplier
        let w = CGFloat(img.width) * scale
        let h = CGFloat(img.height) * scale
        let cx = bounds.midX + pan.x
        let cy = bounds.midY + pan.y
        return CGRect(x: cx - w * 0.5, y: cy - h * 0.5, width: w, height: h)
    }

    private func clampPan() {
        let rect = imageDrawRect()
        guard rect.width > 1, rect.height > 1 else {
            pan = .zero
            return
        }
        let maxPanX = max((rect.width - bounds.width) * 0.5 + 80, 0)
        let maxPanY = max((rect.height - bounds.height) * 0.5 + 80, 0)
        if zoomMultiplier <= 1.01 {
            pan = .zero
        } else {
            pan.x = min(max(pan.x, -maxPanX), maxPanX)
            pan.y = min(max(pan.y, -maxPanY), maxPanY)
        }
    }

    /// Pure testable math: brush keeps a constant screen diameter (`brushSizePoints`),
    /// so zooming into the image makes the brush proportionally FINER on image pixels for precision retouching.
    public nonisolated static func computeBrushWidthRatio(brushSizePoints: CGFloat, drawnImageWidth: CGFloat) -> CGFloat {
        guard drawnImageWidth > 1 else { return 0.03 }
        return min(max(brushSizePoints / drawnImageWidth, 0.0005), 0.45)
    }

    /// Brush diameter in current view points: stays CONSTANT at `brushSizePoints` on screen regardless of zoom!
    private func effectiveBrushViewDiameter() -> CGFloat {
        max(brushSizePoints, 4.0)
    }

    private func brushWidthRatioForImage() -> CGFloat {
        let imgRect = imageDrawRect()
        return Self.computeBrushWidthRatio(brushSizePoints: brushSizePoints, drawnImageWidth: imgRect.width)
    }

    // MARK: - 120Hz Apple Photos Spring Zoom Controls

    private func cancelSpring() {
        springState = nil
        springTimer?.invalidate()
        springTimer = nil
    }

    private func clampedPan(_ candidate: CGPoint, forZoom targetZoom: CGFloat) -> CGPoint {
        guard let img = activeDisplayImage, bounds.width > 4, bounds.height > 4 else { return .zero }
        if targetZoom <= 1.01 { return .zero }
        let scale = fitScale(for: img) * targetZoom
        let w = CGFloat(img.width) * scale
        let h = CGFloat(img.height) * scale
        let maxPanX = max((w - bounds.width) * 0.5 + 80, 0)
        let maxPanY = max((h - bounds.height) * 0.5 + 80, 0)
        return CGPoint(
            x: min(max(candidate.x, -maxPanX), maxPanX),
            y: min(max(candidate.y, -maxPanY), maxPanY)
        )
    }

    private func animateStage(
        toZoom targetZoom: CGFloat,
        toPan targetPan: CGPoint,
        response: CGFloat = 0.30,
        dampingRatio: CGFloat = 0.88
    ) {
        let safeZoom = min(max(targetZoom, minZoomMult), maxZoomMult)
        let safePan = clampedPan(targetPan, forZoom: safeZoom)
        let animate = SettingsStore.shared.settings.enableUIAnimations
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && bounds.width > 20 && bounds.height > 20
        guard animate else {
            cancelSpring()
            zoomMultiplier = safeZoom
            pan = safePan
            reportZoom()
            needsDisplay = true
            return
        }

        let prevLogVel = springState?.logZoom.velocity ?? 0
        let prevPanXVel = springState?.panX.velocity ?? 0
        let prevPanYVel = springState?.panY.velocity ?? 0

        springState = SpringStageState(
            logZoom: AppleSpring1D(value: log(max(zoomMultiplier, 0.05)), target: log(safeZoom), velocity: prevLogVel, response: response, dampingRatio: dampingRatio),
            panX: AppleSpring1D(value: pan.x, target: safePan.x, velocity: prevPanXVel, response: response, dampingRatio: dampingRatio),
            panY: AppleSpring1D(value: pan.y, target: safePan.y, velocity: prevPanYVel, response: response, dampingRatio: dampingRatio),
            lastTimestamp: CACurrentMediaTime()
        )
        if springTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.stepSpring()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            springTimer = timer
        }
    }

    private func stepSpring() {
        guard var st = springState else {
            cancelSpring()
            return
        }
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(max(now - st.lastTimestamp, 1.0 / 240.0), 0.04))
        st.lastTimestamp = now

        st.logZoom.step(dt: dt)
        st.panX.step(dt: dt)
        st.panY.step(dt: dt)

        zoomMultiplier = exp(st.logZoom.value)
        pan = CGPoint(x: st.panX.value, y: st.panY.value)

        if st.isSettled {
            zoomMultiplier = st.targetZoom
            pan = st.targetPan
            cancelSpring()
            reportZoom()
            needsDisplay = true
            return
        }
        springState = st
        reportZoom()
        needsDisplay = true
    }

    private func bounceBackIfNeeded() {
        guard !isActivelyDrawingStroke else { return }
        let clampedZ = min(max(zoomMultiplier, minZoomMult), maxZoomMult)
        let clampedP = clampedPan(pan, forZoom: clampedZ)
        if abs(zoomMultiplier - clampedZ) > 0.004 || hypot(pan.x - clampedP.x, pan.y - clampedP.y) > 0.8 {
            animateStage(toZoom: clampedZ, toPan: clampedP, response: 0.34, dampingRatio: 0.85)
        }
    }

    func resetToFit() {
        animateStage(toZoom: 1.0, toPan: .zero, response: 0.32, dampingRatio: 0.88)
    }

    func zoomToActualPixels() {
        guard let img = activeDisplayImage else { return }
        let backing = window?.backingScaleFactor ?? 2.0
        let fs = max(fitScale(for: img), 0.0001)
        let targetMult = min(max(1.0 / (fs * backing), minZoomMult), maxZoomMult)
        animateStage(toZoom: targetMult, toPan: .zero, response: 0.32, dampingRatio: 0.88)
    }

    func applyZoomFactor(_ factor: CGFloat, around anchor: CGPoint, animated: Bool = true) {
        if animated {
            let baseZoom = springState?.targetZoom ?? zoomMultiplier
            let basePan = springState?.targetPan ?? pan
            let targetZoom = min(max(baseZoom * factor, minZoomMult), maxZoomMult)
            guard abs(targetZoom - baseZoom) > 0.0001 else { return }
            let ratio = targetZoom / max(baseZoom, 0.0001)
            let dx = anchor.x - (bounds.midX + basePan.x)
            let dy = anchor.y - (bounds.midY + basePan.y)
            let targetPan = CGPoint(x: basePan.x - dx * (ratio - 1.0), y: basePan.y - dy * (ratio - 1.0))
            animateStage(toZoom: targetZoom, toPan: targetPan, response: 0.24, dampingRatio: 0.92)
            return
        }

        cancelSpring()
        let oldZoom = zoomMultiplier
        rawPinchZoom = max(rawPinchZoom * factor, 0.12)
        let newZoom = AppleSpringViewportPhysics.rubberBandZoom(rawZoom: rawPinchZoom, minZoom: minZoomMult, maxZoom: maxZoomMult)
        guard abs(newZoom - oldZoom) > 0.0001 else { return }

        let ratio = newZoom / max(oldZoom, 0.0001)
        let dx = anchor.x - (bounds.midX + pan.x)
        let dy = anchor.y - (bounds.midY + pan.y)
        pan.x -= dx * (ratio - 1.0)
        pan.y -= dy * (ratio - 1.0)
        zoomMultiplier = newZoom
        if newZoom <= 1.01 {
            pan.x *= 0.82
            pan.y *= 0.82
        } else {
            clampPan()
        }
        reportZoom()
        needsDisplay = true
    }

    private func reportZoom() {
        guard let img = activeDisplayImage, bounds.width > 10, bounds.height > 10 else {
            coordinator?.reportZoomPercent(max(Int((zoomMultiplier * 100).rounded()), 1))
            return
        }
        let backing = window?.backingScaleFactor ?? 2.0
        let actualScale = fitScale(for: img) * zoomMultiplier * backing
        coordinator?.reportZoomPercent(max(Int((actualScale * 100).rounded()), 1))
    }

    // MARK: - Keyboard Spacebar Pan Support (Zero System Beeps)

    public override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 49 && mods.intersection([.command, .control, .option]).isEmpty {
            setSpaceBarHeld(true)
            return
        }
        // Never fall through unhandled bare keys into super.keyDown (prevents macOS NSBeep!)
        if mods.intersection([.command, .control]).isEmpty {
            return
        }
        super.keyDown(with: event)
    }

    public override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            setSpaceBarHeld(false)
            return
        }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods.intersection([.command, .control]).isEmpty {
            return
        }
        super.keyUp(with: event)
    }

    // MARK: - Trackpad Pinch & Scroll Zoom / Pan (Apple Photos Rubber-Band + Spring)

    public override func magnify(with event: NSEvent) {
        guard activeDisplayImage != nil else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if event.phase == .began || !isPinching {
            isPinching = true
            rawPinchZoom = zoomMultiplier
            cancelSpring()
        }
        let factor = exp(event.magnification)
        applyZoomFactor(factor, around: pt, animated: false)
        if event.phase == .ended || event.phase == .cancelled {
            isPinching = false
            bounceBackIfNeeded()
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        guard activeDisplayImage != nil else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let mods = event.modifierFlags.intersection([.command, .option, .control])

        if event.hasPreciseScrollingDeltas {
            // Trackpad: Cmd/Option+scroll zooms smoothly; bare two-finger scroll pans when zoomed in
            if !mods.isEmpty {
                if event.phase == .began { rawPinchZoom = zoomMultiplier }
                let delta = event.scrollingDeltaY
                let factor = pow(1.008, delta)
                applyZoomFactor(factor, around: pt, animated: false)
                if event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended {
                    bounceBackIfNeeded()
                }
            } else if zoomMultiplier > 1.01 {
                cancelSpring()
                pan.x += event.scrollingDeltaX
                pan.y += event.scrollingDeltaY
                clampPan()
                needsDisplay = true
            }
        } else {
            // Traditional mouse wheel: silky cursor-anchored Apple spring zoom!
            let delta = event.scrollingDeltaY
            if abs(delta) > 0.01 {
                let factor = delta > 0 ? 1.18 : (1.0 / 1.18)
                applyZoomFactor(factor, around: pt, animated: true)
            }
        }
    }

    // MARK: - Pointer Events (Brush, Curtain, Signature, Pan)

    public override func mouseEntered(with event: NSEvent) {
        hoverPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    public override func mouseMoved(with event: NSEvent) {
        hoverPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    public override func mouseExited(with event: NSEvent) {
        hoverPoint = nil
        needsDisplay = true
    }

    public override func otherMouseDown(with event: NSEvent) {
        // Middle mouse drag always pans viewport
        lastPanPoint = convert(event.locationInWindow, from: nil)
        activeDragKind = .panViewport
        NSCursor.closedHand.set()
    }

    public override func otherMouseDragged(with event: NSEvent) {
        if case .panViewport = activeDragKind {
            let pt = convert(event.locationInWindow, from: nil)
            pan.x += pt.x - lastPanPoint.x
            pan.y += pt.y - lastPanPoint.y
            lastPanPoint = pt
            clampPan()
            needsDisplay = true
        }
    }

    public override func otherMouseUp(with event: NSEvent) {
        if case .panViewport = activeDragKind {
            activeDragKind = .none
            NSCursor.arrow.set()
        }
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard !isInteractionDisabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt

        // Space+drag always pans viewport cleanly in both Tone & Eraser modes
        if isSpaceBarHeld {
            lastPanPoint = pt
            activeDragKind = .panViewport
            NSCursor.closedHand.set()
            return
        }

        let imgRect = imageDrawRect()
        guard imgRect.width > 1, imgRect.height > 1 else { return }

        if isEraserMode && !isHoldingOriginal {
            beginBrushStroke(at: pt, imgRect: imgRect, forceRemove: isBrushRemoveMode)
            return
        }

        if !isEraserMode && !isHoldingOriginal {
            // 1. Check Curtain handle hit first (within 20pt horizontal band)
            if showSplitCurtain {
                let splitX = imgRect.minX + imgRect.width * curtainFraction
                if abs(pt.x - splitX) <= 18 && pt.y >= imgRect.minY - 10 && pt.y <= imgRect.maxY + 10 {
                    activeDragKind = .curtain
                    updateCurtain(at: pt, imgRect: imgRect)
                    return
                }
            }

            // 2. Check Signature resize handle & body hit
            if signatureSettings.isEnabled, let sigImg = signatureImage {
                let sigGlobal = signatureGlobalRect(imgRect: imgRect, sigImg: sigImg)
                let handleCenter = CGPoint(x: sigGlobal.maxX, y: sigGlobal.maxY)
                if hypot(pt.x - handleCenter.x, pt.y - handleCenter.y) <= 14 {
                    activeDragKind = .signatureResize(startPercent: signatureSettings.sizePercent, startViewPt: pt)
                    return
                }
                if sigGlobal.insetBy(dx: -4, dy: -4).contains(pt) {
                    activeDragKind = .signatureMove(
                        startNorm: CGPoint(x: signatureSettings.normalizedX, y: signatureSettings.normalizedY),
                        startViewPt: pt
                    )
                    return
                }
            }

            // 3. Otherwise, if zoomed in, left-drag pans the image smoothly
            if zoomMultiplier > 1.01 {
                lastPanPoint = pt
                activeDragKind = .panViewport
                NSCursor.closedHand.set()
                return
            }
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard !isInteractionDisabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt
        let imgRect = imageDrawRect()

        switch activeDragKind {
        case .panViewport:
            pan.x += pt.x - lastPanPoint.x
            pan.y += pt.y - lastPanPoint.y
            lastPanPoint = pt
            clampPan()
            needsDisplay = true

        case .curtain:
            updateCurtain(at: pt, imgRect: imgRect)

        case .signatureMove(let startNorm, let startViewPt):
            guard imgRect.width > 1, imgRect.height > 1 else { return }
            let nx = startNorm.x + (pt.x - startViewPt.x) / imgRect.width
            let ny = startNorm.y + (pt.y - startViewPt.y) / imgRect.height
            signatureSettings.normalizedX = min(max(Double(nx), 0.02), 0.98)
            signatureSettings.normalizedY = min(max(Double(ny), 0.02), 0.98)
            coordinator?.updateSignature(signatureSettings)
            needsDisplay = true

        case .signatureResize(let startPercent, let startViewPt):
            guard imgRect.width > 1 else { return }
            let deltaPct = Double((pt.x - startViewPt.x) / imgRect.width) * 200.0
            signatureSettings.sizePercent = min(max(startPercent + deltaPct, 5.0), 60.0)
            coordinator?.updateSignature(signatureSettings)
            needsDisplay = true

        case .brushStroke:
            continueBrushStroke(at: pt, imgRect: imgRect)

        case .none:
            break
        }
    }

    public override func mouseUp(with event: NSEvent) {
        switch activeDragKind {
        case .brushStroke:
            finishBrushStroke()
        case .panViewport:
            NSCursor.arrow.set()
        default:
            break
        }
        activeDragKind = .none
    }

    public override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard !isInteractionDisabled, isEraserMode, !isHoldingOriginal else { return }
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt
        let imgRect = imageDrawRect()
        guard imgRect.width > 1, imgRect.height > 1 else { return }
        // Right-click drag always trims green mask strokes cleanly
        beginBrushStroke(at: pt, imgRect: imgRect, forceRemove: true)
    }

    public override func rightMouseDragged(with event: NSEvent) {
        guard !isInteractionDisabled, case .brushStroke = activeDragKind else { return }
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt
        continueBrushStroke(at: pt, imgRect: imageDrawRect())
    }

    public override func rightMouseUp(with event: NSEvent) {
        if case .brushStroke = activeDragKind {
            finishBrushStroke()
            activeDragKind = .none
        }
    }

    // MARK: - Brush & Curtain Helpers

    private func updateCurtain(at pt: CGPoint, imgRect: CGRect) {
        guard imgRect.width > 1 else { return }
        let rel = (pt.x - imgRect.minX) / imgRect.width
        curtainFraction = min(max(rel, 0.02), 0.98)
        coordinator?.updateCurtain(curtainFraction)
        needsDisplay = true
    }

    private func normalizedImagePoint(from viewPt: CGPoint, imgRect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max((viewPt.x - imgRect.minX) / max(imgRect.width, 1), 0), 1),
            y: min(max((viewPt.y - imgRect.minY) / max(imgRect.height, 1), 0), 1)
        )
    }

    private func beginBrushStroke(at viewPt: CGPoint, imgRect: CGRect, forceRemove: Bool) {
        let norm = normalizedImagePoint(from: viewPt, imgRect: imgRect)
        let ratio = brushWidthRatioForImage()
        activeStroke = EraserStroke(points: [norm], brushWidthRatio: ratio, isRemoveMask: forceRemove)
        isActivelyDrawingStroke = true
        activeDragKind = .brushStroke
        rebuildMaskOverlayImage()
        needsDisplay = true
    }

    private func continueBrushStroke(at viewPt: CGPoint, imgRect: CGRect) {
        guard activeStroke != nil, imgRect.width > 1, imgRect.height > 1 else { return }
        let norm = normalizedImagePoint(from: viewPt, imgRect: imgRect)
        if let last = activeStroke?.points.last {
            let dx = (norm.x - last.x) * imgRect.width
            let dy = (norm.y - last.y) * imgRect.height
            if hypot(dx, dy) < 1.2 { return }
        }
        activeStroke?.points.append(norm)
        rebuildMaskOverlayImage()
        needsDisplay = true
    }

    private func finishBrushStroke() {
        isActivelyDrawingStroke = false
        guard let stroke = activeStroke else { return }
        activeStroke = nil
        if !stroke.points.isEmpty {
            strokes.append(stroke)
            rebuildMaskOverlayImage()
            coordinator?.commitStroke(stroke)
        }
        needsDisplay = true
    }

    /// Renders all brush strokes into an offscreen tinted green RGBA bitmap (zero beginTransparencyLayer flicker, uniform translucency).
    func rebuildMaskOverlayImage() {
        let allStrokes = activeStroke.map { strokes + [$0] } ?? strokes
        guard !allStrokes.isEmpty, let img = activeDisplayImage else {
            cachedMaskOverlay = nil
            return
        }
        // Cap overlay bitmap at 2048px long edge so fine zoomed-in hairline strokes remain razor-sharp
        let iw = CGFloat(img.width)
        let ih = CGFloat(img.height)
        let maxEdge: CGFloat = 2048
        let scale = min(1.0, maxEdge / max(iw, ih, 1))
        let w = max(Int((iw * scale).rounded()), 1)
        let h = max(Int((ih * scale).rounded()), 1)

        guard let grayMask = MagicEraserEngine.shared.renderMask(strokes: allStrokes, imageSize: CGSize(width: w, height: h)) else {
            cachedMaskOverlay = nil
            return
        }

        // Convert 1-channel mask into premultiplied green RGBA with uniform 0.50 alpha
        var grayBytes = [UInt8](repeating: 0, count: w * h)
        let grayCS = CGColorSpaceCreateDeviceGray()
        let ok = grayBytes.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base, width: w, height: h, bitsPerComponent: 8,
                      bytesPerRow: w, space: grayCS, bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else { return false }
            ctx.draw(grayMask, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else {
            cachedMaskOverlay = nil
            return
        }

        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        // Premultiplied bright emerald green at alpha 132/255 (~52%)
        for i in 0..<(w * h) {
            let m = grayBytes[i]
            if m > 16 {
                let p = i * 4
                let a = UInt8((Int(m) * 132) / 255)
                rgba[p]     = UInt8((36 * Int(a)) / 255)
                rgba[p + 1] = UInt8((228 * Int(a)) / 255)
                rgba[p + 2] = UInt8((142 * Int(a)) / 255)
                rgba[p + 3] = a
            }
        }

        let data = Data(rgba)
        guard let provider = CGDataProvider(data: data as CFData) else {
            cachedMaskOverlay = nil
            return
        }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        cachedMaskOverlay = CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: w * 4, space: srgb, bitmapInfo: info,
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    private func signatureGlobalRect(imgRect: CGRect, sigImg: CGImage) -> CGRect {
        let local = signatureSettings.resolvedRect(
            for: imgRect.size,
            signatureSize: CGSize(width: sigImg.width, height: sigImg.height)
        )
        return CGRect(
            x: imgRect.minX + local.minX,
            y: imgRect.minY + local.minY,
            width: local.width,
            height: local.height
        )
    }

    // MARK: - CoreGraphics Drawing (Exact Flipped Orientation Handling)

    private func drawFlippedCGImage(_ cg: CGImage, in rect: CGRect, context ctx: CGContext, interpolation: CGInterpolationQuality) {
        ctx.saveGState()
        ctx.interpolationQuality = interpolation
        ctx.translateBy(x: 0, y: rect.minY + rect.maxY)
        ctx.scaleBy(x: 1.0, y: -1.0)
        ctx.draw(cg, in: rect)
        ctx.restoreGState()
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // Dark studio canvas backdrop
        let isDark = CanvasDrawingHelpers.isDarkAppearance(for: self)
        (isDark ? NSColor(calibratedRed: 0.065, green: 0.07, blue: 0.085, alpha: 1.0)
                : NSColor(calibratedRed: 0.14, green: 0.145, blue: 0.165, alpha: 1.0)).setFill()
        bounds.fill()

        guard let displayAfter = activeDisplayImage else { return }
        let imgRect = imageDrawRect()
        guard imgRect.width > 1, imgRect.height > 1 else { return }

        let interp: CGInterpolationQuality = zoomMultiplier >= 3.5 ? .none : .high

        // Subtle checkerboard / matte frame behind transparent images
        ctx.saveGState()
        ctx.setFillColor(NSColor(calibratedWhite: 0.11, alpha: 1.0).cgColor)
        ctx.fill(imgRect)
        ctx.restoreGState()

        // 1. Primary Image Layer (Original if holding, otherwise After / Working)
        let mainImg = (isHoldingOriginal ? (beforeImage ?? displayAfter) : displayAfter)
        drawFlippedCGImage(mainImg, in: imgRect, context: ctx, interpolation: interp)

        // 2. Tone Mode: Signature Overlay & Split Curtain Before/After
        if !isEraserMode && !isHoldingOriginal {
            if signatureSettings.isEnabled, let sigImg = signatureImage {
                let sigRect = signatureGlobalRect(imgRect: imgRect, sigImg: sigImg)
                ctx.saveGState()
                ctx.setAlpha(CGFloat(min(max(signatureSettings.opacity, 0.05), 1.0)))
                drawFlippedCGImage(sigImg, in: sigRect, context: ctx, interpolation: .high)
                ctx.restoreGState()

                // Dashed interactive selection box + bottom-right resize handle
                ctx.saveGState()
                ctx.setStrokeColor(NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 0.82).cgColor)
                ctx.setLineWidth(1.25)
                ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.stroke(sigRect)
                ctx.setLineDash(phase: 0, lengths: [])

                let handleRect = CGRect(x: sigRect.maxX - 6.5, y: sigRect.maxY - 6.5, width: 13, height: 13)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fillEllipse(in: handleRect)
                ctx.setStrokeColor(NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0).cgColor)
                ctx.setLineWidth(2.2)
                ctx.strokeEllipse(in: handleRect)
                ctx.restoreGState()
            }

            if showSplitCurtain, let orig = beforeImage {
                let splitX = imgRect.minX + imgRect.width * curtainFraction
                let clipRect = CGRect(x: imgRect.minX, y: imgRect.minY, width: max(splitX - imgRect.minX, 0), height: imgRect.height)

                ctx.saveGState()
                ctx.clip(to: clipRect)
                drawFlippedCGImage(orig, in: imgRect, context: ctx, interpolation: interp)
                ctx.restoreGState()

                // Crisp cyan divider line + circular drag handle
                let clampedHandleY = min(max(bounds.midY, imgRect.minY + 24), imgRect.maxY - 24)
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: 0), blur: 4, color: NSColor.black.withAlphaComponent(0.65).cgColor)
                ctx.setStrokeColor(NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0).cgColor)
                ctx.setLineWidth(2.0)
                ctx.move(to: CGPoint(x: splitX, y: max(imgRect.minY, 0)))
                ctx.addLine(to: CGPoint(x: splitX, y: min(imgRect.maxY, bounds.maxY)))
                ctx.strokePath()

                let circleRect = CGRect(x: splitX - 14, y: clampedHandleY - 14, width: 28, height: 28)
                ctx.setFillColor(NSColor.black.withAlphaComponent(0.78).cgColor)
                ctx.fillEllipse(in: circleRect)
                ctx.setLineWidth(2.0)
                ctx.strokeEllipse(in: circleRect)

                // Draw clean left/right chevrons inside circle handle
                ctx.setShadow(offset: .zero, blur: 0, color: nil)
                ctx.setStrokeColor(NSColor.white.cgColor)
                ctx.setLineWidth(1.6)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.move(to: CGPoint(x: splitX - 3, y: clampedHandleY - 4))
                ctx.addLine(to: CGPoint(x: splitX - 7, y: clampedHandleY))
                ctx.addLine(to: CGPoint(x: splitX - 3, y: clampedHandleY + 4))
                ctx.move(to: CGPoint(x: splitX + 3, y: clampedHandleY - 4))
                ctx.addLine(to: CGPoint(x: splitX + 7, y: clampedHandleY))
                ctx.addLine(to: CGPoint(x: splitX + 3, y: clampedHandleY + 4))
                ctx.strokePath()
                ctx.restoreGState()
            }
        }

        // 3. Magic Eraser Mode: Uniform Green Mask Bitmap Overlay + Live Zoom-Matched Cursor Ring
        if isEraserMode && !isHoldingOriginal {
            if let maskOverlay = cachedMaskOverlay {
                drawFlippedCGImage(maskOverlay, in: imgRect, context: ctx, interpolation: .medium)
            }

            if let hover = hoverPoint, !isInteractionDisabled, !isSpaceBarHeld {
                let d = effectiveBrushViewDiameter()
                let r = max(d * 0.5, 2.5)
                let rect = CGRect(x: hover.x - r, y: hover.y - r, width: r * 2, height: r * 2)
                ctx.saveGState()
                ctx.setLineWidth(2.4)
                ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.7).cgColor)
                ctx.strokeEllipse(in: rect)
                ctx.setLineWidth(1.3)
                let ringColor = isBrushRemoveMode
                    ? NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 0.96)
                    : NSColor(calibratedRed: 0.20, green: 0.94, blue: 0.58, alpha: 0.96)
                ctx.setStrokeColor(ringColor.cgColor)
                ctx.strokeEllipse(in: rect)
                ctx.restoreGState()
            }
        }
    }
}
