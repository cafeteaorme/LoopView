import AppKit
import SwiftUI

// MARK: - Studio 200ms Pure-AppKit Non-Activating NSPanel Tooltip Manager

/// Global macOS floating tooltip engine with exact 200ms hover delay,
/// synchronous pixel-accurate AppKit measurement (zero NSHostingView frame-fighting),
/// and a single unified pointer hit-test monitor (ZERO per-button NSTrackingArea race conditions!).
///
/// Why zero per-button NSTrackingAreas:
/// - Eliminates spurious `mouseExited` flashes when moving Top->Bottom off the macOS titlebar,
///   Left<->Right across adjacent toolbar buttons, or when SwiftUI `.onHover` re-renders a button.
/// - Smooth 50ms inter-button gap grace + 60ms handoff prevents flickering when sweeping across toolbars.
/// - Lightweight 100ms watchdog (active ONLY while pending/visible) cleanly hides if pointer leaves the window.
@MainActor
public final class StudioTooltipManager {
    public static let shared = StudioTooltipManager()

    public nonisolated static let defaultDelaySeconds: TimeInterval = 0.20

    private final class WeakAnchor {
        weak var view: TooltipTrackingNSView?
        init(_ view: TooltipTrackingNSView) { self.view = view }
    }

    private var anchors: [UUID: WeakAnchor] = [:]
    private var panel: NSPanel?
    private var bubbleView: StudioTooltipBubbleNSView?

    private var showWorkItem: DispatchWorkItem?
    private var hideGraceWorkItem: DispatchWorkItem?
    private var watchdogTimer: Timer?

    private var activeOwnerID: UUID?
    private weak var activeAnchorView: TooltipTrackingNSView?
    private var lastPresentedText: String = ""
    private var lastPresentedAnchorRect: CGRect = .zero
    private var localMonitors: [Any] = []
    private var observers: [NSObjectProtocol] = []

    private init() {
        installMonitors()
    }

    // MARK: - Anchor Registration

    func register(anchor: TooltipTrackingNSView) {
        anchors[anchor.ownerID] = WeakAnchor(anchor)
    }

    func unregister(ownerID: UUID) {
        anchors.removeValue(forKey: ownerID)
        if activeOwnerID == ownerID {
            hideImmediately()
        }
    }

    // MARK: - Unified Pointer Hit-Testing (Zero NSTrackingArea Races)

    func evaluatePointerNow() {
        guard NSApp.isActive, let keyWin = NSApp.keyWindow, keyWin.isVisible else {
            hideImmediately()
            return
        }

        let mouse = NSEvent.mouseLocation
        guard let hit = resolveAnchor(at: mouse, in: keyWin) else {
            scheduleHideWithGraceIfVisible()
            return
        }

        // Pointer is inside a valid tooltip anchor -> cancel any pending gap-grace hide!
        hideGraceWorkItem?.cancel()
        hideGraceWorkItem = nil

        let trimmed = hit.tooltipText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            hideImmediately()
            return
        }

        // Already tracking this exact control: do nothing (zero flicker / zero redundant redraws!)
        if activeOwnerID == hit.ownerID, activeAnchorView === hit {
            if panel?.isVisible == true, let rect = hit.currentAnchorScreenRect() {
                let textChanged = (trimmed != lastPresentedText)
                let rectChanged = abs(rect.origin.x - lastPresentedAnchorRect.origin.x) > 0.5
                    || abs(rect.origin.y - lastPresentedAnchorRect.origin.y) > 0.5
                    || abs(rect.width - lastPresentedAnchorRect.width) > 0.5
                if textChanged || rectChanged {
                    present(text: trimmed, anchorScreenRect: rect, sourceWindow: hit.window)
                }
            }
            return
        }

        // Transitioning to a new control (either from empty space or Left<->Right from an adjacent button)
        showWorkItem?.cancel()
        activeOwnerID = hit.ownerID
        activeAnchorView = hit

        let isAlreadyVisible = (panel?.isVisible == true)
        let effectiveDelay = isAlreadyVisible ? min(hit.delay, 0.055) : hit.delay

        let ownerID = hit.ownerID
        let work = DispatchWorkItem { [weak self, weak hit] in
            guard let self,
                  self.activeOwnerID == ownerID,
                  let hit,
                  hit.isEffectivelyVisibleInWindow(),
                  let screenRect = hit.currentAnchorScreenRect() else {
                self?.hideImmediately()
                return
            }

            let liveMouse = NSEvent.mouseLocation
            guard screenRect.insetBy(dx: -2, dy: -2).contains(liveMouse) else {
                self.hideImmediately()
                return
            }

            let liveText = hit.tooltipText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !liveText.isEmpty else {
                self.hideImmediately()
                return
            }

            self.present(text: liveText, anchorScreenRect: screenRect, sourceWindow: hit.window)
        }
        showWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + effectiveDelay, execute: work)
        startWatchdogIfNeeded()
    }

    /// Finds the innermost visible registered anchor in `window` containing `screenPoint`.
    func resolveAnchor(at screenPoint: CGPoint, in window: NSWindow, requireVisibleWindow: Bool = true) -> TooltipTrackingNSView? {
        var staleIDs: [UUID] = []
        var bestView: TooltipTrackingNSView?
        var bestArea: CGFloat = .greatestFiniteMagnitude

        for (id, box) in anchors {
            guard let view = box.view else {
                staleIDs.append(id)
                continue
            }
            guard view.window === window,
                  !view.tooltipText.isEmpty,
                  view.isEffectivelyVisibleInWindow(requireVisibleWindow: requireVisibleWindow),
                  let rect = view.currentAnchorScreenRect(),
                  rect.contains(screenPoint) else {
                continue
            }
            let area = rect.width * rect.height
            if area < bestArea {
                bestArea = area
                bestView = view
            }
        }

        for id in staleIDs {
            anchors.removeValue(forKey: id)
        }
        return bestView
    }

    private func scheduleHideWithGraceIfVisible() {
        showWorkItem?.cancel()
        showWorkItem = nil

        if panel?.isVisible == true {
            // Brief 65ms grace when sweeping across the 4pt gap between adjacent toolbar buttons
            guard hideGraceWorkItem == nil else { return }
            let grace = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.hideGraceWorkItem = nil
                if let keyWin = NSApp.keyWindow,
                   self.resolveAnchor(at: NSEvent.mouseLocation, in: keyWin) != nil {
                    self.evaluatePointerNow()
                } else {
                    self.hideImmediately()
                }
            }
            hideGraceWorkItem = grace
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.065, execute: grace)
        } else {
            hideImmediately()
        }
    }

    public func hide(ownerID: UUID? = nil) {
        if let ownerID, activeOwnerID != nil, activeOwnerID != ownerID {
            return
        }
        hideImmediately()
    }

    private func hideImmediately() {
        showWorkItem?.cancel()
        showWorkItem = nil
        hideGraceWorkItem?.cancel()
        hideGraceWorkItem = nil
        activeOwnerID = nil
        activeAnchorView = nil
        lastPresentedText = ""
        lastPresentedAnchorRect = .zero
        stopWatchdog()
        panel?.orderOut(nil)
    }

    // MARK: - Lightweight Visibility Watchdog (Active ONLY while Pending or Visible)

    private func startWatchdogIfNeeded() {
        guard watchdogTimer == nil else { return }
        watchdogTimer = Timer.scheduledTimer(withTimeInterval: 0.10, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.watchdogTick()
            }
        }
    }

    private func stopWatchdog() {
        watchdogTimer?.invalidate()
        watchdogTimer = nil
    }

    private func watchdogTick() {
        guard NSApp.isActive,
              let keyWin = NSApp.keyWindow,
              keyWin.isVisible,
              let anchor = activeAnchorView,
              anchor.window === keyWin,
              anchor.isEffectivelyVisibleInWindow(),
              let rect = anchor.currentAnchorScreenRect() else {
            hideImmediately()
            return
        }
        let mouse = NSEvent.mouseLocation
        if !rect.insetBy(dx: -2, dy: -2).contains(mouse) {
            // Pointer moved off the button (e.g., straight out of the window onto desktop)
            evaluatePointerNow()
        }
    }

    // MARK: - Pure Frame Math (Unit-Testable)

    /// Computes exact screen-clamped panel frame centered horizontally beneath `anchorScreenRect`,
    /// flipping cleanly above when near the bottom edge of `screenVisibleFrame`.
    public nonisolated static func computePanelFrame(
        tipSize: CGSize,
        anchorScreenRect: CGRect,
        screenVisibleFrame: CGRect,
        gap: CGFloat = 7,
        margin: CGFloat = 10
    ) -> CGRect {
        let w = ceil(tipSize.width)
        let h = ceil(tipSize.height)

        var originY = anchorScreenRect.minY - h - gap
        if originY < screenVisibleFrame.minY + margin {
            originY = anchorScreenRect.maxY + gap
        }
        originY = min(max(originY, screenVisibleFrame.minY + margin), screenVisibleFrame.maxY - h - margin)

        var originX = anchorScreenRect.midX - w * 0.5
        originX = min(max(originX, screenVisibleFrame.minX + margin), screenVisibleFrame.maxX - w - margin)

        return CGRect(x: originX.rounded(), y: originY.rounded(), width: w, height: h)
    }

    // MARK: - Presentation

    private func present(text: String, anchorScreenRect: CGRect, sourceWindow: NSWindow?) {
        let parsed = Self.parseTooltipText(text)
        let isDark = resolveIsDark(for: sourceWindow)
        let p = ensurePanel()
        let content = ensureBubbleView(in: p)

        let tipSize = content.configure(bodyText: parsed.body, shortcutBadge: parsed.shortcut, isDark: isDark)

        let screenFrame = Self.screenContaining(point: CGPoint(x: anchorScreenRect.midX, y: anchorScreenRect.midY))?.visibleFrame
            ?? sourceWindow?.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        let frame = Self.computePanelFrame(
            tipSize: tipSize,
            anchorScreenRect: anchorScreenRect,
            screenVisibleFrame: screenFrame
        )

        p.setFrame(frame, display: true)
        content.frame = CGRect(origin: .zero, size: frame.size)
        p.invalidateShadow()
        content.needsDisplay = true
        p.orderFrontRegardless()
        lastPresentedText = text
        lastPresentedAnchorRect = anchorScreenRect
        startWatchdogIfNeeded()
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }
        let p = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: 120, height: 28),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        p.isFloatingPanel = true
        p.level = .statusBar
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = true
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel = p
        return p
    }

    private func ensureBubbleView(in panel: NSPanel) -> StudioTooltipBubbleNSView {
        if let existing = bubbleView {
            return existing
        }
        let view = StudioTooltipBubbleNSView(frame: CGRect(x: 0, y: 0, width: 120, height: 28))
        panel.contentView = view
        bubbleView = view
        return view
    }

    private func resolveIsDark(for window: NSWindow?) -> Bool {
        switch SettingsStore.shared.settings.appearance {
        case .dark: return true
        case .light: return false
        case .system:
            let app = window?.effectiveAppearance ?? NSApp.effectiveAppearance
            return app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
    }

    private static func screenContaining(point: CGPoint) -> NSScreen? {
        NSScreen.screens.first(where: { $0.frame.contains(point) })
    }

    private func installMonitors() {
        // 1. Unified pointer movement monitor: works identically from Top->Bottom, Bottom->Top, Left<->Right!
        if let moveMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .mouseEntered, .mouseExited],
            handler: { [weak self] event in
                self?.evaluatePointerNow()
                return event
            }
        ) {
            localMonitors.append(moveMonitor)
        }

        // 2. Instant dismiss on any click, scroll, drag, or keypress
        let dismissMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]
        if let dismissMonitor = NSEvent.addLocalMonitorForEvents(matching: dismissMask, handler: { [weak self] event in
            self?.hideImmediately()
            return event
        }) {
            localMonitors.append(dismissMonitor)
        }

        let nc = NotificationCenter.default
        let dismissNames: [Notification.Name] = [
            NSApplication.didResignActiveNotification,
            NSWindow.didMoveNotification,
            NSWindow.didResizeNotification,
            NSWindow.willCloseNotification,
            NSWindow.didResignKeyNotification
        ]
        for name in dismissNames {
            observers.append(
                nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.hideImmediately()
                    }
                }
            )
        }
    }

    // MARK: - Shortcut Pill Parser

    /// Extracts trailing parenthesized shortcut badges like "(⌘⇧R)", "（⌘O）", "(Space)", "(Esc)", "(P)"
    /// so the bubble displays a crisp keyboard keycap pill alongside the description.
    public nonisolated static func parseTooltipText(_ raw: String) -> (body: String, shortcut: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", nil) }

        let pairs: [(open: Character, close: Character)] = [("(", ")"), ("（", "）")]
        for (openCh, closeCh) in pairs {
            guard trimmed.last == closeCh,
                  let openIdx = trimmed.lastIndex(of: openCh) else { continue }
            let inside = String(trimmed[trimmed.index(after: openIdx)..<trimmed.index(before: trimmed.endIndex)])
                .trimmingCharacters(in: .whitespaces)
            let prefix = String(trimmed[..<openIdx]).trimmingCharacters(in: .whitespaces)
            guard !prefix.isEmpty, !inside.isEmpty, inside.count <= 22 else { continue }

            let lower = inside.lowercased()
            let shortcutSignals = [
                "⌘", "⇧", "⌥", "⌃", "⌫", "←", "→", "↑", "↓",
                "cmd+", "ctrl+", "alt+", "shift+", "option+",
                "esc", "tab", "space", "空格", "空白鍵", "espacio", "espace", "leertaste", "espaço", "пробел",
                "快捷键", "快捷鍵", "ショートカット"
            ]
            let isSingleKey = (inside.count == 1) && (inside.first?.isLetter == true || inside.first?.isNumber == true || "[]?0".contains(inside))
            let looksLikeShortcut = isSingleKey || shortcutSignals.contains(where: { lower.contains($0) })
            if looksLikeShortcut {
                let cleanedBadge = inside
                    .replacingOccurrences(of: "快捷键 ", with: "")
                    .replacingOccurrences(of: "快捷鍵 ", with: "")
                    .trimmingCharacters(in: .whitespaces)
                return (prefix, cleanedBadge)
            }
        }

        return (trimmed, nil)
    }
}

// MARK: - Pure AppKit Synchronously-Measured Tooltip Bubble View (Zero NSHostingView Offset)

@MainActor
private final class StudioTooltipBubbleNSView: NSView {
    private var bodyAttributed: NSAttributedString = NSAttributedString()
    private var badgeAttributed: NSAttributedString?
    private var bodyDrawSize: CGSize = .zero
    private var badgeDrawSize: CGSize = .zero
    private var isDark: Bool = true

    private let padH: CGFloat = 10
    private let padV: CGFloat = 6
    private let gapBetweenBodyAndBadge: CGFloat = 8
    private let badgePadH: CGFloat = 6
    private let badgePadV: CGFloat = 2
    private let maxTotalWidth: CGFloat = 336

    override var isFlipped: Bool { true }

    @discardableResult
    func configure(bodyText: String, shortcutBadge: String?, isDark: Bool) -> CGSize {
        self.isDark = isDark

        let bodyFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        let bodyColor = isDark
            ? NSColor(calibratedWhite: 0.96, alpha: 0.96)
            : NSColor(calibratedWhite: 0.10, alpha: 0.95)
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byWordWrapping
        para.alignment = .left
        para.lineSpacing = 1.5

        let bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .foregroundColor: bodyColor,
            .paragraphStyle: para
        ]
        bodyAttributed = NSAttributedString(string: bodyText, attributes: bodyAttrs)

        var badgePillWidth: CGFloat = 0
        var badgePillHeight: CGFloat = 0
        if let badge = shortcutBadge, !badge.isEmpty {
            let badgeFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold)
            let badgeColor = isDark
                ? NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0)
                : NSColor(calibratedRed: 0.04, green: 0.48, blue: 0.74, alpha: 1.0)
            let attr = NSAttributedString(string: badge, attributes: [
                .font: badgeFont,
                .foregroundColor: badgeColor
            ])
            badgeAttributed = attr
            let raw = attr.boundingRect(
                with: CGSize(width: 140, height: 30),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            )
            badgeDrawSize = CGSize(width: ceil(raw.width) + 2, height: ceil(raw.height))
            badgePillWidth = badgeDrawSize.width + badgePadH * 2
            badgePillHeight = badgeDrawSize.height + badgePadV * 2
        } else {
            badgeAttributed = nil
            badgeDrawSize = .zero
        }

        let reservedForBadge = badgePillWidth > 0 ? (gapBetweenBodyAndBadge + badgePillWidth) : 0
        let maxBodyW = max(maxTotalWidth - padH * 2 - reservedForBadge, 80)
        let rawBody = bodyAttributed.boundingRect(
            with: CGSize(width: maxBodyW, height: 180),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        bodyDrawSize = CGSize(width: ceil(rawBody.width) + 3, height: ceil(rawBody.height))

        let totalW = min(max(padH * 2 + bodyDrawSize.width + reservedForBadge, 44), maxTotalWidth)
        let contentH = max(bodyDrawSize.height, badgePillHeight)
        let totalH = max(padV * 2 + contentH, 26)
        return CGSize(width: ceil(totalW), height: ceil(totalH))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        let cardRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: cardRect, xRadius: 8, yRadius: 8)

        let bgColor = isDark
            ? NSColor(calibratedRed: 0.125, green: 0.135, blue: 0.165, alpha: 0.97)
            : NSColor(calibratedWhite: 0.985, alpha: 0.98)
        bgColor.setFill()
        path.fill()

        let borderColor = isDark
            ? NSColor.white.withAlphaComponent(0.18)
            : NSColor.black.withAlphaComponent(0.16)
        borderColor.setStroke()
        path.lineWidth = 1.0
        path.stroke()

        // Draw body text vertically centered
        let bodyY = ((bounds.height - bodyDrawSize.height) * 0.5).rounded()
        let bodyRect = CGRect(x: padH, y: bodyY, width: bodyDrawSize.width, height: bodyDrawSize.height)
        bodyAttributed.draw(with: bodyRect, options: [.usesLineFragmentOrigin, .usesFontLeading])

        // Draw optional shortcut keycap pill
        if let badgeAttr = badgeAttributed {
            let pillW = badgeDrawSize.width + badgePadH * 2
            let pillH = badgeDrawSize.height + badgePadV * 2
            let pillX = bounds.width - padH - pillW
            let pillY = ((bounds.height - pillH) * 0.5).rounded()
            let pillRect = CGRect(x: pillX, y: pillY, width: pillW, height: pillH)
            let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 4.5, yRadius: 4.5)

            let cyan = NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0)
            cyan.withAlphaComponent(isDark ? 0.18 : 0.13).setFill()
            pillPath.fill()
            cyan.withAlphaComponent(0.45).setStroke()
            pillPath.lineWidth = 0.75
            pillPath.stroke()

            let textRect = CGRect(
                x: pillRect.minX + badgePadH,
                y: pillRect.minY + badgePadV,
                width: badgeDrawSize.width,
                height: badgeDrawSize.height
            )
            badgeAttr.draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
    }
}

// MARK: - Environment Visibility Gate (Prevents Ghost Tooltips from Opacity-0 Workspaces)

private struct StudioTooltipsEnabledKey: EnvironmentKey {
    static let defaultValue: Bool = true
}

public extension EnvironmentValues {
    var studioTooltipsEnabled: Bool {
        get { self[StudioTooltipsEnabledKey.self] }
        set { self[StudioTooltipsEnabledKey.self] = newValue }
    }
}

// MARK: - Passive Click-Through Anchor Probe (ZERO Per-View NSTrackingAreas!)

private struct TooltipAnchorView: NSViewRepresentable {
    let ownerID: UUID
    let text: String
    let delay: TimeInterval
    let isEnabled: Bool

    func makeNSView(context: Context) -> TooltipTrackingNSView {
        let view = TooltipTrackingNSView()
        view.ownerID = ownerID
        view.tooltipText = text
        view.delay = delay
        view.isTooltipEnabled = isEnabled
        return view
    }

    func updateNSView(_ nsView: TooltipTrackingNSView, context: Context) {
        if nsView.ownerID != ownerID {
            StudioTooltipManager.shared.unregister(ownerID: nsView.ownerID)
            nsView.ownerID = ownerID
            if nsView.window != nil {
                StudioTooltipManager.shared.register(anchor: nsView)
            }
        }
        nsView.tooltipText = text
        nsView.delay = delay
        if nsView.isTooltipEnabled && !isEnabled {
            StudioTooltipManager.shared.hide(ownerID: ownerID)
        }
        nsView.isTooltipEnabled = isEnabled
        if nsView.window != nil {
            StudioTooltipManager.shared.register(anchor: nsView)
        }
    }
}

final class TooltipTrackingNSView: NSView {
    var ownerID: UUID = UUID()
    var tooltipText: String = ""
    var delay: TimeInterval = StudioTooltipManager.defaultDelaySeconds
    var isTooltipEnabled: Bool = true

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // CRITICAL (macOS 14+): default `clipsToBounds` is false, which makes `visibleRect` equal
        // the ENTIRE window rect! Must stay true so `bounds.intersection(visibleRect)` is exact.
        self.clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        self.clipsToBounds = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Completely click-through so underlying controls retain 100% hit area
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let win = window {
            // Ensure this window delivers `.mouseMoved` events to our unified local monitor
            win.acceptsMouseMovedEvents = true
            StudioTooltipManager.shared.register(anchor: self)
        } else {
            StudioTooltipManager.shared.unregister(ownerID: ownerID)
        }
    }

    /// Walks Environment gate, NSView superview chain, AND CALayer superlayer chain to reject hidden workspaces.
    func isEffectivelyVisibleInWindow(requireVisibleWindow: Bool = true) -> Bool {
        guard isTooltipEnabled else { return false }
        guard let win = window, (!requireVisibleWindow || win.isVisible) else { return false }
        guard !isHiddenOrHasHiddenAncestor else { return false }

        let vis = bounds.intersection(visibleRect)
        guard !vis.isNull, vis.width > 1, vis.height > 1 else { return false }

        var firstLayer: CALayer? = self.layer
        var curView: NSView? = self
        while let v = curView {
            if v.isHidden || v.alphaValue < 0.05 {
                return false
            }
            if let l = v.layer {
                if l.isHidden || l.opacity < 0.05 {
                    return false
                }
                if firstLayer == nil {
                    firstLayer = l
                }
            }
            curView = v.superview
        }

        var curLayer: CALayer? = firstLayer
        while let l = curLayer {
            if l.isHidden || l.opacity < 0.05 {
                return false
            }
            curLayer = l.superlayer
        }

        return true
    }

    func currentAnchorScreenRect() -> CGRect? {
        guard let win = window else { return nil }
        let vis = bounds.intersection(visibleRect)
        guard !vis.isNull, vis.width > 1, vis.height > 1 else { return nil }
        let rectInWin = convert(vis, to: nil)
        let screenRect = win.convertToScreen(rectInWin)
        guard screenRect.width > 1, screenRect.height > 1 else { return nil }
        return screenRect
    }

    deinit {
        let id = ownerID
        Task { @MainActor in
            StudioTooltipManager.shared.unregister(ownerID: id)
        }
    }
}

// MARK: - SwiftUI View Extension

private struct StudioTooltipModifier: ViewModifier {
    let text: String
    let delay: TimeInterval
    @Environment(\.studioTooltipsEnabled) private var tooltipsEnabled
    @State private var ownerID = UUID()

    func body(content: Content) -> some View {
        content
            .background(
                TooltipAnchorView(ownerID: ownerID, text: text, delay: delay, isEnabled: tooltipsEnabled)
                    .allowsHitTesting(false)
            )
            .onChange(of: tooltipsEnabled) { _, enabled in
                if !enabled {
                    StudioTooltipManager.shared.hide(ownerID: ownerID)
                }
            }
            .onDisappear {
                StudioTooltipManager.shared.unregister(ownerID: ownerID)
            }
    }
}

public extension View {
    /// Displays a fast (default 200ms) native floating studio tooltip with automatic shortcut badge & screen-edge clamping.
    func studioTooltip(_ text: String, delay: TimeInterval = StudioTooltipManager.defaultDelaySeconds) -> some View {
        modifier(StudioTooltipModifier(text: text, delay: delay))
    }
}
