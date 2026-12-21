import AppKit
import SwiftUI

/// Crisp macOS-style shortcut keycap badge displaying live bindings from `ShortcutManager`.
public struct ShortcutBadgeView: View {
    public let text: String
    public var highlighted: Bool

    @Environment(\.colorScheme) private var scheme

    public init(text: String, highlighted: Bool = false) {
        self.text = text
        self.highlighted = highlighted
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(highlighted ? StudioTheme.accentCyan : .primary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(highlighted ? StudioTheme.accentCyan.opacity(0.16) : StudioTheme.elevatedSurface(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(
                        highlighted ? StudioTheme.accentCyan.opacity(0.65) : StudioTheme.strongBorder(scheme),
                        lineWidth: 1
                    )
            )
    }
}

/// Interactive shortcut recorder row with AppKit key-event capture, live conflict warning, and per-row reset.
public struct ShortcutRecorderRow: View {
    public let action: ShortcutAction
    @ObservedObject public var shortcutManager: ShortcutManager
    @ObservedObject public var l10n: L10n
    @Binding public var recordingAction: ShortcutAction?

    @Environment(\.colorScheme) private var scheme
    @State private var conflictText: String?

    public init(
        action: ShortcutAction,
        shortcutManager: ShortcutManager,
        l10n: L10n,
        recordingAction: Binding<ShortcutAction?>
    ) {
        self.action = action
        self.shortcutManager = shortcutManager
        self.l10n = l10n
        self._recordingAction = recordingAction
    }

    private var isRecording: Bool {
        recordingAction == action
    }

    private var activeCombo: KeyCombo {
        shortcutManager.combo(for: action)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(l10n.t(action.localizationKey))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                ZStack {
                    Button {
                        conflictText = nil
                        if isRecording {
                            recordingAction = nil
                        } else {
                            recordingAction = action
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if isRecording {
                                Circle()
                                    .fill(StudioTheme.accentCyan)
                                    .frame(width: 6, height: 6)
                                Text(l10n.t("settings.shortcuts.recording"))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(StudioTheme.accentCyan)
                            } else {
                                Text(activeCombo.displayString)
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(shortcutManager.isCustomized(action) ? StudioTheme.accentCyan : .primary)
                            }
                        }
                        .frame(minWidth: 108, minHeight: 24)
                        .padding(.horizontal, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isRecording ? StudioTheme.accentCyan.opacity(0.16) : StudioTheme.cardBackground(scheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(
                                    isRecording ? StudioTheme.accentCyan : StudioTheme.strongBorder(scheme),
                                    lineWidth: isRecording ? 1.5 : 1
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .studioTooltip(l10n.t("settings.shortcuts.clickToRecord"))

                    if isRecording {
                        ShortcutKeyCaptureRepresentable(
                            onCapture: { combo in
                                handleCapturedCombo(combo)
                            },
                            onCancel: {
                                recordingAction = nil
                            }
                        )
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                    }
                }

                Button {
                    shortcutManager.resetAction(action)
                    conflictText = nil
                    if isRecording { recordingAction = nil }
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(shortcutManager.isCustomized(action) ? Color.secondary : Color.secondary.opacity(0.28))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .disabled(!shortcutManager.isCustomized(action))
                .studioTooltip(l10n.t("settings.shortcuts.resetOne"))
            }

            if let conflictText {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(StudioTheme.maybeAmber)
                    Text(conflictText)
                        .font(.system(size: 11))
                        .foregroundStyle(StudioTheme.maybeAmber)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func handleCapturedCombo(_ combo: KeyCombo) {
        let collisions = shortcutManager.conflicts(for: combo, excluding: action)
        if let first = collisions.first {
            // Swap cleanly when assigning a colliding combo so neither action loses a binding,
            // and show a clear conflict notice naming the swapped action.
            let previousCombo = shortcutManager.combo(for: action)
            shortcutManager.setCombo(combo, for: action)
            shortcutManager.setCombo(previousCombo, for: first)
            conflictText = l10n.t("settings.shortcuts.conflict", l10n.t(first.localizationKey))
        } else {
            shortcutManager.setCombo(combo, for: action)
            conflictText = nil
        }
        recordingAction = nil
    }
}

/// Invisible AppKit first-responder key capture view active only while recording a shortcut.
struct ShortcutKeyCaptureRepresentable: NSViewRepresentable {
    let onCapture: (KeyCombo) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> KeyCaptureNSView {
        let view = KeyCaptureNSView()
        view.onCapture = onCapture
        view.onCancel = onCancel
        return view
    }

    func updateNSView(_ nsView: KeyCaptureNSView, context: Context) {
        nsView.onCapture = onCapture
        nsView.onCancel = onCancel
        nsView.beginCaptureIfNeeded()
    }

    static func dismantleNSView(_ nsView: KeyCaptureNSView, coordinator: ()) {
        nsView.stopCapture()
    }
}

final class KeyCaptureNSView: NSView {
    @MainActor static var isCapturing: Bool = false

    var onCapture: ((KeyCombo) -> Void)?
    var onCancel: (() -> Void)?
    private var monitor: Any?

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            beginCaptureIfNeeded()
        } else {
            stopCapture()
        }
    }

    func beginCaptureIfNeeded() {
        guard monitor == nil else { return }
        Self.isCapturing = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            // Escape cancels recording without changing the binding
            if event.keyCode == 53 && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                self.stopCapture()
                self.onCancel?()
                return nil
            }
            if let combo = KeyCombo(event: event) {
                self.stopCapture()
                self.onCapture?(combo)
                return nil
            }
            return nil
        }
    }

    func stopCapture() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        Self.isCapturing = false
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        Task { @MainActor in
            KeyCaptureNSView.isCapturing = false
        }
    }
}
