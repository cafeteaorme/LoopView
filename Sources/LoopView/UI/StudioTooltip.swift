import AppKit
import SwiftUI

// MARK: - Studio 200ms Non-Activating NSPanel Tooltip Manager

/// Global macOS floating tooltip engine with exact 200ms hover delay,
/// automatic screen-edge clamping, shortcut keycap pill parsing, and instant dismiss on click/exit.
/// Never steals window focus and is never clipped by ScrollViews, Toolbars, or small windows.
@MainActor
public final class StudioTooltipManager {
    public static let shared = StudioTooltipManager()

    public nonisolated static let defaultDelaySeconds: TimeInterval = 0.20

    private var panel: NSPanel?
    private var hostingView: NSHostingView<StudioTooltipBubbleView>?
    private var showWorkItem: DispatchWorkItem?
    private var activeOwnerID: UUID?
    private var globalMonitors: [Any] = []

    private init() {
        installDismissMonitors()
    }

    /// Schedules showing a tooltip anchored to `anchorScreenRect` after `delay` (default 200ms).
    public func scheduleShow(
        ownerID: UUID,
        text: String,
        anchorScreenRect: CGRect,
        delay: TimeInterval = StudioTooltipManager.defaultDelaySeconds
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            hide(ownerID: ownerID)
            return
        }

        showWorkItem?.cancel()
        activeOwnerID = ownerID

        // If a tooltip is already visible for another button, switch smoothly with a brief 60ms handoff
        let effectiveDelay = (panel?.isVisible == true) ? min(delay, 0.06) : delay

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.activeOwnerID == ownerID else { return }
            self.present(text: trimmed, anchorScreenRect: anchorScreenRect)
        }
        showWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + effectiveDelay, execute: work)
    }

    public func hide(ownerID: UUID? = nil) {
        if let ownerID, activeOwnerID != nil, activeOwnerID != ownerID {
            return
        }
        showWorkItem?.cancel()
        showWorkItem = nil
        activeOwnerID = nil
        panel?.orderOut(nil)
    }

    // MARK: - Presentation & Edge Clamping

    private func present(text: String, anchorScreenRect: CGRect) {
        let parsed = Self.parseTooltipText(text)
        let appearance = resolvedAppearance()
        let bubble = StudioTooltipBubbleView(
            bodyText: parsed.body,
            shortcutBadge: parsed.shortcut
        )

        let p = ensurePanel()
        p.appearance = appearance

        if let hv = hostingView {
            hv.rootView = bubble
        } else {
            let hv = NSHostingView(rootView: bubble)
            p.contentView = hv
            hostingView = hv
        }

        hostingView?.layoutSubtreeIfNeeded()
        let fitting = hostingView?.fittingSize ?? CGSize(width: 220, height: 32)
        let tipSize = CGSize(
            width: min(max(ceil(fitting.width), 48), 340),
            height: max(ceil(fitting.height), 26)
        )

        let screenFrame = Self.screenContaining(point: CGPoint(x: anchorScreenRect.midX, y: anchorScreenRect.midY))?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        let gap: CGFloat = 7
        let margin: CGFloat = 10

        // Prefer directly below the anchor control; flip above if near bottom edge of screen
        var originY = anchorScreenRect.minY - tipSize.height - gap
        if originY < screenFrame.minY + margin {
            originY = anchorScreenRect.maxY + gap
        }
        originY = min(max(originY, screenFrame.minY + margin), screenFrame.maxY - tipSize.height - margin)

        var originX = anchorScreenRect.midX - tipSize.width * 0.5
        originX = min(max(originX, screenFrame.minX + margin), screenFrame.maxX - tipSize.width - margin)

        p.setFrame(CGRect(origin: CGPoint(x: originX.rounded(), y: originY.rounded()), size: tipSize), display: true)
        p.orderFrontRegardless()
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }
        let p = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: 200, height: 32),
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
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel = p
        return p
    }

    private func resolvedAppearance() -> NSAppearance? {
        switch SettingsStore.shared.settings.appearance {
        case .dark: return NSAppearance(named: .darkAqua)
        case .light: return NSAppearance(named: .aqua)
        case .system: return NSApp.effectiveAppearance
        }
    }

    private static func screenContaining(point: CGPoint) -> NSScreen? {
        NSScreen.screens.first(where: { $0.frame.contains(point) })
    }

    private func installDismissMonitors() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.hide()
            return event
        }) {
            globalMonitors.append(monitor)
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.hide()
            }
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

            // Check if parenthesized suffix looks like a keyboard shortcut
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

// MARK: - Bubble SwiftUI View

private struct StudioTooltipBubbleView: View {
    let bodyText: String
    let shortcutBadge: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(bodyText)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(scheme == .dark ? Color.white.opacity(0.94) : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)

            if let badge = shortcutBadge, !badge.isEmpty {
                Text(badge)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(StudioTheme.accentCyan)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .fill(StudioTheme.accentCyan.opacity(scheme == .dark ? 0.18 : 0.13))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .strokeBorder(StudioTheme.accentCyan.opacity(0.45), lineWidth: 0.75)
                    )
                    .fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: 332, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(scheme == .dark ? Color(red: 0.13, green: 0.14, blue: 0.17).opacity(0.97) : Color(nsColor: .windowBackgroundColor).opacity(0.98))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(StudioTheme.strongBorder(scheme), lineWidth: 1)
        )
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Invisible AppKit Anchor Probe for Exact Screen Rect + Zero-Flicker Hover

private struct TooltipAnchorView: NSViewRepresentable {
    let ownerID: UUID
    let text: String
    let delay: TimeInterval

    func makeNSView(context: Context) -> TooltipTrackingNSView {
        let view = TooltipTrackingNSView()
        view.ownerID = ownerID
        view.tooltipText = text
        view.delay = delay
        return view
    }

    func updateNSView(_ nsView: TooltipTrackingNSView, context: Context) {
        nsView.ownerID = ownerID
        nsView.tooltipText = text
        nsView.delay = delay
    }
}

private final class TooltipTrackingNSView: NSView {
    var ownerID: UUID = UUID()
    var tooltipText: String = ""
    var delay: TimeInterval = StudioTooltipManager.defaultDelaySeconds
    private var trackingAreaRef: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Completely transparent to clicks and drags so underlying buttons keep 100% full hit area
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard let win = window, !tooltipText.isEmpty else { return }
        let rectInWin = convert(bounds, to: nil)
        let screenRect = win.convertToScreen(rectInWin)
        Task { @MainActor [ownerID, tooltipText, delay] in
            StudioTooltipManager.shared.scheduleShow(
                ownerID: ownerID,
                text: tooltipText,
                anchorScreenRect: screenRect,
                delay: delay
            )
        }
    }

    override func mouseExited(with event: NSEvent) {
        Task { @MainActor [ownerID] in
            StudioTooltipManager.shared.hide(ownerID: ownerID)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            Task { @MainActor [ownerID] in
                StudioTooltipManager.shared.hide(ownerID: ownerID)
            }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    deinit {
        let id = ownerID
        Task { @MainActor in
            StudioTooltipManager.shared.hide(ownerID: id)
        }
    }
}

// MARK: - SwiftUI View Extension

private struct StudioTooltipModifier: ViewModifier {
    let text: String
    let delay: TimeInterval
    @State private var ownerID = UUID()

    func body(content: Content) -> some View {
        content
            .background(
                TooltipAnchorView(ownerID: ownerID, text: text, delay: delay)
                    .allowsHitTesting(false)
            )
            .onDisappear {
                StudioTooltipManager.shared.hide(ownerID: ownerID)
            }
    }
}

public extension View {
    /// Displays a fast (default 200ms) native floating studio tooltip with automatic shortcut badge & screen-edge clamping.
    func studioTooltip(_ text: String, delay: TimeInterval = StudioTooltipManager.defaultDelaySeconds) -> some View {
        modifier(StudioTooltipModifier(text: text, delay: delay))
    }
}
