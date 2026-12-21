import AppKit
import SwiftUI
import UniformTypeIdentifiers

public extension Notification.Name {
    static let loopViewRetouchSpacePanChanged = Notification.Name("com.ayanamid.loopview.retouchSpacePanChanged")
}

// MARK: - Zero-Beep Native Resizable Window Subclass

/// Suppresses macOS `NSBeep()` when unhandled keys reach the Retouch window responder chain
/// (e.g., right after clicking sidebar buttons or dragging adjustment sliders).
private final class RetouchStudioWindow: NSWindow {
    override func noResponder(for eventSelector: Selector) {
        if eventSelector == #selector(NSResponder.keyDown(with:))
            || eventSelector == #selector(NSResponder.keyUp(with:)) {
            return
        }
        super.noResponder(for: eventSelector)
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods.intersection([.command, .control]).isEmpty {
            return
        }
        super.keyDown(with: event)
    }
}

// MARK: - Independent Resizable macOS Window Controller for Retouch Studio

@MainActor
public final class RetouchStudioWindowController: NSObject, NSWindowDelegate {
    public static let shared = RetouchStudioWindowController()

    private var window: NSWindow?
    private weak var boundStore: AppStore?
    private var appearanceObserver: NSObjectProtocol?

    private override init() {
        super.init()
        appearanceObserver = NotificationCenter.default.addObserver(
            forName: .looopWindowAppearanceDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncAppearance()
            }
        }
    }

    public var isOpen: Bool {
        window?.isVisible == true
    }

    public func open(store: AppStore, item: MediaItem) {
        boundStore = store
        store.retouchTargetItem = item

        let rootView = RetouchStudioSheet(
            store: store,
            item: item,
            onCloseWindow: { [weak self] in
                self?.close()
            }
        )
        .preferredColorScheme(resolvedColorScheme(store.settings.appearance))

        if let existing = window {
            existing.contentViewController = NSHostingController(rootView: rootView)
            existing.title = "\(store.l10n.t("retouch.title")) — \(item.name)"
            syncAppearance()
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: rootView)
        let win = RetouchStudioWindow(contentViewController: hosting)
        win.title = "\(store.l10n.t("retouch.title")) — \(item.name)"
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        win.minSize = NSSize(width: 900, height: 580)
        win.collectionBehavior = [.fullScreenPrimary, .managed]
        win.isReleasedWhenClosed = false
        win.delegate = self

        let defaultSize = NSSize(width: 1240, height: 800)
        win.setContentSize(defaultSize)
        if !win.setFrameUsingName("LoopViewRetouchStudioWindow") {
            win.center()
        }
        win.setFrameAutosaveName("LoopViewRetouchStudioWindow")

        self.window = win
        syncAppearance()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func updateWindowTitle(itemName: String) {
        guard let win = window, let store = boundStore else { return }
        win.title = "\(store.l10n.t("retouch.title")) — \(itemName)"
    }

    public func close() {
        StudioTooltipManager.shared.hide()
        window?.close()
    }

    public func windowWillClose(_ notification: Notification) {
        StudioTooltipManager.shared.hide()
        boundStore?.retouchTargetItem = nil
    }

    private func syncAppearance() {
        guard let win = window, let store = boundStore else { return }
        switch store.settings.appearance {
        case .dark: win.appearance = NSAppearance(named: .darkAqua)
        case .light: win.appearance = NSAppearance(named: .aqua)
        case .system: win.appearance = nil
        }
    }

    private func resolvedColorScheme(_ appearance: AppAppearance) -> ColorScheme? {
        switch appearance {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

// MARK: - Retouch Studio Tool Mode

private enum RetouchStudioToolMode: String, CaseIterable, Identifiable {
    case tone
    case eraser

    var id: String { rawValue }
}

// MARK: - Retouch Studio View (Resizable Window, Zoomable Native Stage, Metal Tone + Signature + Core ML Magic Eraser)

public struct RetouchStudioSheet: View {
    @ObservedObject public var store: AppStore
    @ObservedObject private var retouchStore: RetouchPresetStore
    @ObservedObject private var eraserModelManager: MagicEraserModelManager
    @ObservedObject private var l10n: L10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    public var onCloseWindow: (() -> Void)?

    @State private var toolMode: RetouchStudioToolMode = .tone
    @State private var currentItem: MediaItem

    // Image state: untouched original vs working (after any Magic Eraser passes) vs tone-adjusted preview
    @State private var baseOriginalPreviewCG: CGImage?
    @State private var workingPreviewCG: CGImage?
    @State private var processedPreviewCG: CGImage?

    // Full-resolution working image & undo/redo history stacks for lossless Magic Eraser edits
    @State private var workingFullResCG: CGImage?
    @State private var erasedFullResUndoStack: [CGImage] = []
    @State private var erasedFullResRedoStack: [CGImage] = []
    @State private var hasAppliedEraser: Bool = false

    @State private var signatureCG: CGImage?
    @State private var tintedSignatureCG: CGImage?
    @State private var signaturePreviewNS: NSImage?
    @State private var isLoadingImage = true
    @State private var isSaving = false
    @State private var renderTask: Task<Void, Never>?
    @State private var keyDownMonitor: Any?
    @State private var keyUpMonitor: Any?

    // Interactive zoomable stage state
    @State private var curtainFraction: CGFloat = 0.5
    @State private var showSplitCurtain: Bool = true
    @State private var isHoldingOriginal: Bool = false
    @State private var stageZoomPercent: Int = 100
    @State private var zoomStepTrigger: (id: Int, factor: CGFloat) = (0, 1.0)
    @State private var zoomFitTrigger: Int = 0
    @State private var zoom100Trigger: Int = 0
    @State private var lastRenderDurationMs: Double = 0

    // Magic Eraser brush & inference state
    @State private var eraserStrokes: [EraserStroke] = []
    @State private var eraserRedoStack: [EraserStroke] = []
    @State private var brushSizePx: Double = 36
    @State private var isBrushRemoveMode: Bool = false
    @State private var isInpainting: Bool = false
    @State private var lastInpaintDurationMs: Double = 0
    @State private var eraserErrorMessage: String?

    // Inline save-preset state (zero system alerts)
    @State private var isAddingPreset: Bool = false
    @State private var newPresetName: String = ""

    public init(store: AppStore, item: MediaItem, onCloseWindow: (() -> Void)? = nil) {
        self.store = store
        self._retouchStore = ObservedObject(wrappedValue: store.retouchStore)
        self._eraserModelManager = ObservedObject(wrappedValue: store.magicEraserModelManager)
        self._l10n = ObservedObject(wrappedValue: store.l10n)
        self._currentItem = State(initialValue: item)
        self.onCloseWindow = onCloseWindow
    }

    private var currentItemIndex: Int? {
        store.filteredItems.firstIndex(where: { $0.id == currentItem.id })
    }

    private var canNavigatePrev: Bool {
        guard let idx = currentItemIndex else { return false }
        return idx > 0
    }

    private var canNavigateNext: Bool {
        guard let idx = currentItemIndex else { return false }
        return idx + 1 < store.filteredItems.count
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(StudioTheme.subtleBorder(scheme))

            HStack(spacing: 0) {
                leftControlsSidebar
                    .frame(width: 322)
                    .background(StudioTheme.panelBackground(scheme))

                Divider().overlay(StudioTheme.subtleBorder(scheme))

                rightInteractiveStage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider().overlay(StudioTheme.subtleBorder(scheme))
            footerBar
        }
        .frame(minWidth: 900, minHeight: 580)
        .background(StudioTheme.windowBackground(scheme))
        .task(id: currentItem.id) {
            RetouchStudioWindowController.shared.updateWindowTitle(itemName: currentItem.name)
            await loadPreviewSource(for: currentItem)
        }
        .onAppear {
            refreshSignatureAsset()
            eraserModelManager.refreshStatus()
            installWindowKeyMonitor()
        }
        .onChange(of: retouchStore.currentRecipe.adjustments) { _, _ in
            scheduleRender()
        }
        .onChange(of: retouchStore.currentRecipe.strength) { _, _ in
            scheduleRender()
        }
        .onChange(of: retouchStore.currentRecipe.signature.imagePath) { _, _ in
            refreshSignatureAsset()
        }
        .onChange(of: retouchStore.currentRecipe.signature.tintMode) { _, _ in
            refreshSignaturePreviewImage()
        }
        .onDisappear {
            renderTask?.cancel()
            renderTask = nil
            removeWindowKeyMonitor()
        }
    }

    private func closeStudio() {
        if let onCloseWindow {
            onCloseWindow()
        } else {
            dismiss()
        }
    }

    // MARK: - Window-Scoped Keyboard Shortcuts (Zero-Beep, Works Even After Clicking Buttons/Sliders)

    private func installWindowKeyMonitor() {
        guard keyDownMonitor == nil else { return }
        keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Only handle keys when the Retouch Studio window is key
            guard let keyWin = NSApp.keyWindow,
                  keyWin.frameAutosaveName == "LoopViewRetouchStudioWindow" else {
                return event
            }
            if let tv = keyWin.firstResponder as? NSTextView, tv.isEditable {
                return event
            }

            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let ch = event.charactersIgnoringModifiers?.lowercased() ?? ""

            // Spacebar hold: pan viewport smoothly even right after touching a button or slider!
            if event.keyCode == 49 && mods.isEmpty {
                NotificationCenter.default.post(name: .loopViewRetouchSpacePanChanged, object: true)
                return nil
            }
            // Esc closes studio
            if event.keyCode == 53 && mods.isEmpty {
                closeStudio()
                return nil
            }
            // Left / Right arrows navigate images silently
            if mods.isEmpty && event.keyCode == 123 {
                navigateItem(delta: -1)
                return nil
            }
            if mods.isEmpty && event.keyCode == 124 {
                navigateItem(delta: 1)
                return nil
            }
            // Cmd+0: Fit to Window
            if mods == .command && ch == "0" {
                zoomFitTrigger += 1
                return nil
            }
            // Cmd+1: 100% actual pixels
            if mods == .command && ch == "1" {
                zoom100Trigger += 1
                return nil
            }
            // Cmd+= / Cmd++: Zoom in; Cmd+-: Zoom out
            if mods == .command && (ch == "=" || ch == "+") {
                zoomStepTrigger = (zoomStepTrigger.id + 1, 1.25)
                return nil
            }
            if mods == .command && ch == "-" {
                zoomStepTrigger = (zoomStepTrigger.id + 1, 0.8)
                return nil
            }
            // Cmd+Z / Cmd+Shift+Z: always intercept in Retouch window so disabled main-window menu items NEVER NSBeep!
            if mods == .command && ch == "z" {
                if toolMode == .eraser {
                    if !eraserStrokes.isEmpty {
                        undoBrushStroke()
                    } else if !erasedFullResUndoStack.isEmpty {
                        undoLastEraseResult()
                    }
                }
                return nil
            }
            if mods == [.command, .shift] && ch == "z" {
                if toolMode == .eraser {
                    if !eraserRedoStack.isEmpty {
                        redoBrushStroke()
                    } else if !erasedFullResRedoStack.isEmpty {
                        redoLastEraseResult()
                    }
                }
                return nil
            }
            // [ / ]: brush size in Eraser mode (swallowed silently in Tone mode too)
            if mods.isEmpty && ch == "[" {
                if toolMode == .eraser {
                    brushSizePx = max(8, brushSizePx - 6)
                }
                return nil
            }
            if mods.isEmpty && ch == "]" {
                if toolMode == .eraser {
                    brushSizePx = min(140, brushSizePx + 6)
                }
                return nil
            }
            // Zero-Beep Iron Rule: consume all remaining bare (non-Cmd/non-Ctrl) keys so focused Sliders/Buttons NEVER beep!
            if mods.intersection([.command, .control]).isEmpty {
                return nil
            }
            return event
        }

        keyUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { event in
            guard let keyWin = NSApp.keyWindow,
                  keyWin.frameAutosaveName == "LoopViewRetouchStudioWindow" else {
                return event
            }
            if event.keyCode == 49 {
                NotificationCenter.default.post(name: .loopViewRetouchSpacePanChanged, object: false)
                return nil
            }
            return event
        }
    }

    private func removeWindowKeyMonitor() {
        if let monitor = keyDownMonitor {
            NSEvent.removeMonitor(monitor)
            keyDownMonitor = nil
        }
        if let monitor = keyUpMonitor {
            NSEvent.removeMonitor(monitor)
            keyUpMonitor = nil
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(StudioTheme.accentCyan)
                Text(l10n.t("retouch.title"))
                    .font(.system(size: 14.5, weight: .semibold))
            }

            Divider().frame(height: 16).opacity(0.45)

            // Prev / Next image navigation within current container
            HStack(spacing: 4) {
                Button {
                    navigateItem(delta: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canNavigatePrev || isInpainting)
                .opacity((canNavigatePrev && !isInpainting) ? 1 : 0.35)
                .studioTooltip(l10n.t("tip.retouch.prevImage"))

                Text(currentItem.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 210, alignment: .leading)

                Button {
                    navigateItem(delta: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canNavigateNext || isInpainting)
                .opacity((canNavigateNext && !isInpainting) ? 1 : 0.35)
                .studioTooltip(l10n.t("tip.retouch.nextImage"))
            }

            Spacer(minLength: 8)

            // Center Mode Switcher: Tone & Signature <-> Magic Eraser
            HStack(spacing: 2) {
                modeTabButton(
                    mode: .tone,
                    symbol: "slider.horizontal.3",
                    title: l10n.t("retouch.mode.tone")
                )
                modeTabButton(
                    mode: .eraser,
                    symbol: "eraser.line.dashed",
                    title: l10n.t("retouch.mode.eraser")
                )
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(StudioTheme.cardBackground(scheme)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1))

            Spacer(minLength: 8)

            // Engine telemetry pill
            HStack(spacing: 5) {
                Image(systemName: toolMode == .eraser ? "sparkles" : (store.retouchEngine.isMetalAvailable ? "cpu" : "gauge.medium"))
                    .font(.system(size: 10.5, weight: .semibold))
                if toolMode == .eraser {
                    Text("Core ML")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    if lastInpaintDurationMs > 0 {
                        Text(String(format: "%.0f ms", lastInpaintDurationMs))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(store.retouchEngine.isMetalAvailable ? "Metal GPU" : "CPU")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    if lastRenderDurationMs > 0 {
                        Text(String(format: "%.1f ms", lastRenderDurationMs))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .foregroundStyle(StudioTheme.accentCyan)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Capsule(style: .continuous).fill(StudioTheme.accentCyan.opacity(0.12)))
            .overlay(Capsule(style: .continuous).strokeBorder(StudioTheme.accentCyan.opacity(0.32), lineWidth: 1))

            if toolMode == .tone {
                Button {
                    showSplitCurtain.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "slider.horizontal.below.rectangle")
                            .font(.system(size: 11.5, weight: .medium))
                        Text(l10n.t("retouch.splitCompare"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(showSplitCurtain ? StudioTheme.accentCyan : .secondary)
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(showSplitCurtain ? StudioTheme.accentCyan.opacity(0.16) : StudioTheme.cardBackground(scheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(showSplitCurtain ? StudioTheme.accentCyan.opacity(0.45) : StudioTheme.subtleBorder(scheme), lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .studioTooltip(l10n.t("tip.retouch.splitCompare"))
            }

            // Hold-to-view-original button
            Text(l10n.t("retouch.holdOriginal"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isHoldingOriginal ? .white : .primary)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHoldingOriginal ? StudioTheme.accentViolet : StudioTheme.cardBackground(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
                )
                .contentShape(Rectangle())
                .studioTooltip(l10n.t("tip.retouch.holdOriginal"))
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !isHoldingOriginal { isHoldingOriginal = true }
                        }
                        .onEnded { _ in
                            isHoldingOriginal = false
                        }
                )
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background(StudioTheme.panelBackground(scheme))
    }

    private func modeTabButton(mode: RetouchStudioToolMode, symbol: String, title: String) -> some View {
        let selected = toolMode == mode
        return Button {
            toolMode = mode
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? .white : .secondary)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        selected
                        ? AnyShapeStyle(LinearGradient(colors: [StudioTheme.accentCyan.opacity(0.92), StudioTheme.accentViolet.opacity(0.92)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        : AnyShapeStyle(Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .studioTooltip(l10n.t("tip.retouch.mode.\(mode.rawValue)"))
    }

    // MARK: - Left Controls Sidebar

    private var leftControlsSidebar: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 12) {
                if toolMode == .tone {
                    presetsCard
                    strengthCard
                    slidersCard
                    signatureCard
                } else {
                    magicEraserModelCard
                    magicEraserBrushCard
                    magicEraserHistoryCard
                }
            }
            .padding(12)
        }
    }

    // MARK: - Magic Eraser Sidebar Cards

    private var magicEraserModelCard: some View {
        controlCard(title: l10n.t("retouch.eraser.modelSection")) {
            VStack(alignment: .leading, spacing: 8) {
                switch eraserModelManager.status {
                case .notInstalled:
                    Text(l10n.t("retouch.eraser.modelDesc"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        eraserModelManager.downloadDefaultModel()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 12.5))
                            Text(l10n.t("retouch.eraser.downloadModel"))
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(LinearGradient(colors: [StudioTheme.accentCyan, StudioTheme.accentViolet], startPoint: .leading, endPoint: .trailing))
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .studioTooltip(l10n.t("tip.retouch.eraser.downloadModel"))

                    Button {
                        promptImportModelPackage()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 11))
                            Text(l10n.t("retouch.eraser.importModel"))
                                .font(.system(size: 11, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 25)
                        .background(RoundedRectangle(cornerRadius: 6).fill(StudioTheme.elevatedSurface(scheme)))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .studioTooltip(l10n.t("tip.retouch.eraser.importModel"))

                case .downloading(let progress, let fileName):
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(l10n.t("retouch.eraser.downloading", Int((progress * 100).rounded())))
                                .font(.system(size: 11.5, weight: .semibold))
                            Spacer()
                            Text(fileName)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(value: progress, total: 1.0)
                        Button(l10n.t("common.cancel")) {
                            eraserModelManager.cancelDownload()
                        }
                        .controlSize(.small)
                    }

                case .compiling:
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(l10n.t("retouch.eraser.compiling"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }

                case .ready(let modelName, let inputSize):
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(StudioTheme.approvedGreen)
                            .font(.system(size: 13))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(modelName)
                                .font(.system(size: 12, weight: .semibold))
                            Text(l10n.t("retouch.eraser.modelReadyMeta", inputSize, inputSize))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 6) {
                        Button {
                            promptImportModelPackage()
                        } label: {
                            Text(l10n.t("retouch.eraser.replaceModel"))
                                .font(.system(size: 11, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .frame(height: 24)
                                .background(RoundedRectangle(cornerRadius: 6).fill(StudioTheme.elevatedSurface(scheme)))
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .studioTooltip(l10n.t("tip.retouch.eraser.importModel"))

                        Button {
                            eraserModelManager.deleteInstalledModel()
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                                .foregroundStyle(StudioTheme.rejectedRed)
                                .frame(width: 28, height: 24)
                                .background(RoundedRectangle(cornerRadius: 6).fill(StudioTheme.elevatedSurface(scheme)))
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .studioTooltip(l10n.t("retouch.eraser.removeModel"))
                    }

                case .failed(let errText):
                    VStack(alignment: .leading, spacing: 6) {
                        Text(errText)
                            .font(.system(size: 11))
                            .foregroundStyle(StudioTheme.rejectedRed)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(l10n.t("retouch.eraser.retryDownload")) {
                            eraserModelManager.downloadDefaultModel()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private var magicEraserBrushCard: some View {
        controlCard(title: l10n.t("retouch.eraser.brushSection")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 4) {
                    Button {
                        isBrushRemoveMode = false
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "paintbrush.pointed.fill")
                                .font(.system(size: 11))
                            Text(l10n.t("retouch.eraser.toolPaint"))
                                .font(.system(size: 11.5, weight: !isBrushRemoveMode ? .semibold : .medium))
                        }
                        .foregroundStyle(!isBrushRemoveMode ? .white : .secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 27)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(!isBrushRemoveMode ? StudioTheme.approvedGreen.opacity(0.85) : StudioTheme.elevatedSurface(scheme))
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .studioTooltip(l10n.t("tip.retouch.eraser.toolPaint"))

                    Button {
                        isBrushRemoveMode = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "eraser.fill")
                                .font(.system(size: 11))
                            Text(l10n.t("retouch.eraser.toolUnpaint"))
                                .font(.system(size: 11.5, weight: isBrushRemoveMode ? .semibold : .medium))
                        }
                        .foregroundStyle(isBrushRemoveMode ? .white : .secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 27)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isBrushRemoveMode ? StudioTheme.accentCyan.opacity(0.85) : StudioTheme.elevatedSurface(scheme))
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .studioTooltip(l10n.t("tip.retouch.eraser.toolUnpaint"))
                }

                VStack(spacing: 2) {
                    HStack {
                        Text(l10n.t("retouch.eraser.brushSize"))
                            .font(.system(size: 11.5, weight: .medium))
                        Spacer()
                        Text("\(Int(brushSizePx.rounded())) px")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(StudioTheme.accentCyan)
                    }
                    Slider(value: $brushSizePx, in: 8...140, step: 2)
                        .controlSize(.small)
                        .focusable(false)
                }

                HStack(spacing: 5) {
                    Button {
                        undoBrushStroke()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 10.5))
                            Text(l10n.t("canvas.toolbar.undo"))
                                .font(.system(size: 11, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 25)
                        .background(RoundedRectangle(cornerRadius: 6).fill(StudioTheme.elevatedSurface(scheme)))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(eraserStrokes.isEmpty || isInpainting)
                    .opacity((eraserStrokes.isEmpty || isInpainting) ? 0.4 : 1)
                    .studioTooltip(l10n.t("tip.retouch.eraser.undoStroke"))

                    Button {
                        redoBrushStroke()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.uturn.forward")
                                .font(.system(size: 10.5))
                            Text(l10n.t("canvas.toolbar.redo"))
                                .font(.system(size: 11, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 25)
                        .background(RoundedRectangle(cornerRadius: 6).fill(StudioTheme.elevatedSurface(scheme)))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(eraserRedoStack.isEmpty || isInpainting)
                    .opacity((eraserRedoStack.isEmpty || isInpainting) ? 0.4 : 1)
                    .studioTooltip(l10n.t("tip.retouch.eraser.redoStroke"))

                    Button {
                        eraserStrokes.removeAll()
                        eraserRedoStack.removeAll()
                    } label: {
                        Text(l10n.t("retouch.eraser.clearMask"))
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8)
                            .frame(height: 25)
                            .background(RoundedRectangle(cornerRadius: 6).fill(StudioTheme.elevatedSurface(scheme)))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(eraserStrokes.isEmpty || isInpainting)
                    .opacity((eraserStrokes.isEmpty || isInpainting) ? 0.4 : 1)
                    .studioTooltip(l10n.t("tip.retouch.eraser.clearMask"))
                }

                let canErase = (eraserModelManager.status.isReady || FileManager.default.fileExists(atPath: eraserModelManager.defaultPackageURL.path))
                    && !eraserStrokes.isEmpty && !isInpainting && workingPreviewCG != nil
                Button {
                    runMagicEraserInpaint()
                } label: {
                    HStack(spacing: 6) {
                        if isInpainting {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        Text(isInpainting ? l10n.t("retouch.eraser.running") : l10n.t("retouch.eraser.runErase"))
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(
                                canErase
                                ? AnyShapeStyle(LinearGradient(colors: [StudioTheme.approvedGreen, StudioTheme.accentCyan], startPoint: .leading, endPoint: .trailing))
                                : AnyShapeStyle(Color.secondary.opacity(0.28))
                            )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canErase)
                .studioTooltip(l10n.t("tip.retouch.eraser.runErase"))

                if let err = eraserErrorMessage {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(StudioTheme.rejectedRed)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(l10n.t("retouch.eraser.paintHint"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var magicEraserHistoryCard: some View {
        controlCard(title: l10n.t("retouch.eraser.historySection")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    Button {
                        undoLastEraseResult()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.uturn.backward.circle")
                                .font(.system(size: 11))
                            Text(l10n.t("retouch.eraser.undoErase"))
                                .font(.system(size: 11, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 27)
                        .background(RoundedRectangle(cornerRadius: 6).fill(StudioTheme.elevatedSurface(scheme)))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(erasedFullResUndoStack.isEmpty || isInpainting)
                    .opacity((erasedFullResUndoStack.isEmpty || isInpainting) ? 0.4 : 1)
                    .studioTooltip(l10n.t("tip.retouch.eraser.undoErase"))

                    Button {
                        redoLastEraseResult()
                    } label: {
                        Image(systemName: "arrow.uturn.forward.circle")
                            .font(.system(size: 12))
                            .frame(width: 28, height: 27)
                            .background(RoundedRectangle(cornerRadius: 6).fill(StudioTheme.elevatedSurface(scheme)))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(erasedFullResRedoStack.isEmpty || isInpainting)
                    .opacity((erasedFullResRedoStack.isEmpty || isInpainting) ? 0.4 : 1)
                    .studioTooltip(l10n.t("tip.retouch.eraser.redoErase"))

                    Button {
                        restoreOriginalImage()
                    } label: {
                        Text(l10n.t("retouch.eraser.restoreOriginal"))
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8)
                            .frame(height: 27)
                            .background(RoundedRectangle(cornerRadius: 6).fill(StudioTheme.elevatedSurface(scheme)))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!hasAppliedEraser || isInpainting)
                    .opacity((!hasAppliedEraser || isInpainting) ? 0.4 : 1)
                    .studioTooltip(l10n.t("tip.retouch.eraser.restoreOriginal"))
                }

                if hasAppliedEraser {
                    Button {
                        promptSaveErasedOnly()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "photo.badge.checkmark")
                                .font(.system(size: 11.5))
                                .foregroundStyle(StudioTheme.accentCyan)
                            Text(l10n.t("retouch.eraser.saveErasedOnly"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 27)
                        .background(RoundedRectangle(cornerRadius: 6).fill(StudioTheme.accentCyan.opacity(0.12)))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.accentCyan.opacity(0.35), lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSaving || isInpainting)
                    .studioTooltip(l10n.t("tip.retouch.eraser.saveErasedOnly"))
                }
            }
        }
    }

    // MARK: - Tone & Signature Sidebar Cards

    private var presetsCard: some View {
        controlCard(title: l10n.t("retouch.section.presets")) {
            VStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(retouchStore.builtInPresets) { preset in
                        let isMatched = retouchStore.currentRecipe.adjustments == preset.recipe.adjustments
                            && retouchStore.currentRecipe.strength == preset.recipe.strength
                        let title = preset.localizationKey.map { l10n.t($0) } ?? preset.name
                        Button {
                            retouchStore.applyPreset(preset)
                        } label: {
                            Text(title)
                                .font(.system(size: 11.5, weight: isMatched ? .semibold : .medium))
                                .lineLimit(1)
                                .foregroundStyle(isMatched ? .white : .primary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isMatched ? StudioTheme.accentCyan.opacity(0.88) : StudioTheme.elevatedSurface(scheme))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(isMatched ? StudioTheme.accentCyan : StudioTheme.subtleBorder(scheme), lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .studioTooltip(l10n.t("tip.retouch.applyPreset", title))
                    }
                }

                if !retouchStore.userPresets.isEmpty {
                    Divider().opacity(0.4)
                    VStack(spacing: 4) {
                        ForEach(retouchStore.userPresets) { preset in
                            let isMatched = retouchStore.currentRecipe == preset.recipe
                            HStack(spacing: 6) {
                                Button {
                                    retouchStore.applyPreset(preset)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "bookmark.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(isMatched ? StudioTheme.accentCyan : .secondary)
                                        Text(preset.name)
                                            .font(.system(size: 11.5, weight: isMatched ? .semibold : .medium))
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 8)
                                    .frame(height: 25)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(isMatched ? StudioTheme.accentCyan.opacity(0.16) : StudioTheme.elevatedSurface(scheme))
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .studioTooltip(l10n.t("tip.retouch.applyPreset", preset.name))

                                Button {
                                    retouchStore.deleteUserPreset(id: preset.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 24, height: 24)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .studioTooltip(l10n.t("retouch.preset.delete"))
                            }
                        }
                    }
                }

                if isAddingPreset {
                    HStack(spacing: 6) {
                        TextField(l10n.t("retouch.preset.namePlaceholder"), text: $newPresetName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))
                            .onSubmit {
                                commitNewPreset()
                            }

                        Button(l10n.t("retouch.preset.saveConfirm")) {
                            commitNewPreset()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Button {
                            isAddingPreset = false
                            newPresetName = ""
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10.5))
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Button {
                        newPresetName = ""
                        isAddingPreset = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 11.5))
                            Text(l10n.t("retouch.preset.saveCurrent"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(StudioTheme.accentCyan)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(StudioTheme.accentCyan.opacity(0.10))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(StudioTheme.accentCyan.opacity(0.32), lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .studioTooltip(l10n.t("tip.retouch.savePreset"))
                }
            }
        }
    }

    private var strengthCard: some View {
        controlCard(title: l10n.t("retouch.section.strength")) {
            VStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(RetouchStrength.allCases) { s in
                        let selected = retouchStore.currentRecipe.strength == s
                        Button {
                            retouchStore.currentRecipe.strength = s
                        } label: {
                            Text(l10n.t(s.localizationKey))
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? .white : .secondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(selected ? StudioTheme.accentViolet.opacity(0.9) : StudioTheme.elevatedSurface(scheme))
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .studioTooltip(l10n.t("tip.retouch.strength.\(s.rawValue)"))
                    }
                }

                HStack(spacing: 6) {
                    Button {
                        retouchStore.resetToNeutral()
                    } label: {
                        Text(l10n.t("retouch.action.resetNeutral"))
                            .font(.system(size: 11, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                            .background(RoundedRectangle(cornerRadius: 6).fill(StudioTheme.elevatedSurface(scheme)))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .studioTooltip(l10n.t("tip.retouch.resetNeutral"))

                    Button {
                        retouchStore.resetToIllustrationDefault()
                    } label: {
                        Text(l10n.t("retouch.action.resetDefault"))
                            .font(.system(size: 11, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                            .background(RoundedRectangle(cornerRadius: 6).fill(StudioTheme.elevatedSurface(scheme)))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .studioTooltip(l10n.t("tip.retouch.resetDefault"))
                }
            }
        }
    }

    private var slidersCard: some View {
        controlCard(title: l10n.t("retouch.section.adjustments")) {
            VStack(spacing: 9) {
                adjustmentSliderRow(label: l10n.t("retouch.slider.brightness"), value: $retouchStore.currentRecipe.adjustments.brightness, range: -100...100, defaultReset: 0)
                adjustmentSliderRow(label: l10n.t("retouch.slider.contrast"), value: $retouchStore.currentRecipe.adjustments.contrast, range: -100...100, defaultReset: 0)
                adjustmentSliderRow(label: l10n.t("retouch.slider.highlights"), value: $retouchStore.currentRecipe.adjustments.highlights, range: -100...100, defaultReset: 0)
                adjustmentSliderRow(label: l10n.t("retouch.slider.shadows"), value: $retouchStore.currentRecipe.adjustments.shadows, range: -100...100, defaultReset: 0)
                adjustmentSliderRow(label: l10n.t("retouch.slider.whites"), value: $retouchStore.currentRecipe.adjustments.whites, range: -100...100, defaultReset: 0)
                adjustmentSliderRow(label: l10n.t("retouch.slider.blacks"), value: $retouchStore.currentRecipe.adjustments.blacks, range: -100...100, defaultReset: 0)
                adjustmentSliderRow(label: l10n.t("retouch.slider.vibrance"), value: $retouchStore.currentRecipe.adjustments.vibrance, range: -100...100, defaultReset: 0)
                adjustmentSliderRow(label: l10n.t("retouch.slider.sharpness"), value: $retouchStore.currentRecipe.adjustments.sharpness, range: 0...100, defaultReset: 0)
            }
        }
    }

    private func adjustmentSliderRow(
        label: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        defaultReset: Double
    ) -> some View {
        let rounded = Int(value.wrappedValue.rounded())
        let formatted = rounded > 0 ? "+\(rounded)" : "\(rounded)"
        return VStack(spacing: 2) {
            HStack {
                Text(label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .onTapGesture(count: 2) {
                        value.wrappedValue = defaultReset
                    }
                    .studioTooltip(l10n.t("retouch.slider.doubleClickReset"))
                Spacer()
                Text(formatted)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(rounded == 0 ? Color.secondary : StudioTheme.accentCyan)
                    .frame(width: 40, alignment: .trailing)
            }
            Slider(value: value, in: range, step: 1)
                .controlSize(.small)
                .focusable(false)
        }
    }

    private var signatureCard: some View {
        controlCard(title: l10n.t("retouch.section.signature")) {
            VStack(alignment: .leading, spacing: 9) {
                Toggle(isOn: $retouchStore.currentRecipe.signature.isEnabled) {
                    Text(l10n.t("retouch.signature.enable"))
                        .font(.system(size: 12, weight: .medium))
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                HStack(spacing: 6) {
                    Button {
                        chooseSignatureFile()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "signature")
                                .font(.system(size: 11.5))
                            Text(l10n.t("retouch.signature.chooseFile"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 6).fill(StudioTheme.elevatedSurface(scheme)))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .studioTooltip(l10n.t("tip.retouch.signature.chooseFile"))

                    if retouchStore.currentRecipe.signature.imagePath != nil {
                        Button {
                            retouchStore.currentRecipe.signature.imagePath = nil
                            retouchStore.currentRecipe.signature.isEnabled = false
                            signatureCG = nil
                            tintedSignatureCG = nil
                            signaturePreviewNS = nil
                        } label: {
                            Image(systemName: "xmark.circle")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(width: 26, height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .studioTooltip(l10n.t("retouch.signature.clear"))
                    }
                }

                if let sigURL = retouchStore.currentRecipe.signature.imageURL {
                    HStack(spacing: 8) {
                        if let preview = signaturePreviewNS {
                            Image(nsImage: preview)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 44, height: 26)
                                .padding(3)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.35)))
                        }
                        Text(sigURL.lastPathComponent)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                if retouchStore.currentRecipe.signature.isEnabled {
                    HStack(spacing: 4) {
                        ForEach(SignatureTintMode.allCases) { mode in
                            let selected = retouchStore.currentRecipe.signature.tintMode == mode
                            Button {
                                retouchStore.currentRecipe.signature.tintMode = mode
                            } label: {
                                Text(l10n.t(mode.localizationKey))
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .white : .secondary)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 24)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(selected ? StudioTheme.accentCyan.opacity(0.85) : StudioTheme.elevatedSurface(scheme))
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .studioTooltip(l10n.t("tip.retouch.signature.tint.\(mode.rawValue)"))
                        }
                    }

                    VStack(spacing: 2) {
                        HStack {
                            Text(l10n.t("retouch.signature.size"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(retouchStore.currentRecipe.signature.sizePercent.rounded()))%")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(StudioTheme.accentCyan)
                        }
                        Slider(value: $retouchStore.currentRecipe.signature.sizePercent, in: 5...60, step: 1)
                            .controlSize(.small)
                            .focusable(false)
                    }

                    VStack(spacing: 2) {
                        HStack {
                            Text(l10n.t("retouch.signature.opacity"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int((retouchStore.currentRecipe.signature.opacity * 100).rounded()))%")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(StudioTheme.accentCyan)
                        }
                        Slider(value: $retouchStore.currentRecipe.signature.opacity, in: 0.1...1.0, step: 0.02)
                            .controlSize(.small)
                            .focusable(false)
                    }

                    Text(l10n.t("retouch.signature.dragHint"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Right Zoomable Native AppKit Stage + Floating Zoom Pill

    private var rightInteractiveStage: some View {
        ZStack {
            if isLoadingImage || baseOriginalPreviewCG == nil {
                Color.black.opacity(0.88)
                ProgressView()
                    .controlSize(.regular)
            } else {
                RetouchStageViewRepresentable(
                    itemID: currentItem.id,
                    beforeImage: baseOriginalPreviewCG,
                    afterImage: (toolMode == .eraser ? workingPreviewCG : (processedPreviewCG ?? workingPreviewCG)),
                    isEraserMode: toolMode == .eraser,
                    showSplitCurtain: showSplitCurtain,
                    isHoldingOriginal: isHoldingOriginal,
                    isInteractionDisabled: isInpainting,
                    curtainFraction: $curtainFraction,
                    zoomPercent: $stageZoomPercent,
                    zoomStepTrigger: zoomStepTrigger,
                    zoomFitTrigger: zoomFitTrigger,
                    zoom100Trigger: zoom100Trigger,
                    signatureImage: tintedSignatureCG,
                    signatureSettings: $retouchStore.currentRecipe.signature,
                    eraserStrokes: $eraserStrokes,
                    brushSizePoints: CGFloat(brushSizePx),
                    isBrushRemoveMode: isBrushRemoveMode,
                    onStrokeCommitted: {
                        eraserRedoStack.removeAll()
                        eraserErrorMessage = nil
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Top stage status badges
            VStack {
                HStack {
                    if toolMode == .tone && (showSplitCurtain || isHoldingOriginal) {
                        stagePill(text: l10n.t("retouch.badge.before"), accent: false)
                    } else if toolMode == .eraser && isHoldingOriginal {
                        stagePill(text: l10n.t("retouch.badge.before"), accent: false)
                    } else if toolMode == .eraser {
                        stagePill(text: l10n.t("retouch.mode.eraser"), accent: true)
                    }
                    Spacer()
                    if toolMode == .tone && !isHoldingOriginal {
                        stagePill(text: l10n.t("retouch.badge.after"), accent: true)
                    } else if toolMode == .eraser && hasAppliedEraser && !isHoldingOriginal {
                        stagePill(text: l10n.t("retouch.eraser.editedBadge"), accent: false)
                    }
                }
                .padding(14)
                .allowsHitTesting(false)

                Spacer()

                // Bottom Floating Zoom & Pan Toolbar Pill
                if !isLoadingImage && baseOriginalPreviewCG != nil {
                    stageZoomControlPill
                        .padding(.bottom, 14)
                }
            }

            // Busy overlay during Core ML inference
            if isInpainting {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.large)
                    Text(l10n.t("retouch.eraser.running"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.75)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(StudioTheme.accentCyan.opacity(0.45), lineWidth: 1))
            }
        }
    }

    private var stageZoomControlPill: some View {
        HStack(spacing: 4) {
            StudioIconButton(
                systemImage: "minus.magnifyingglass",
                label: l10n.t("retouch.zoom.out"),
                tooltip: l10n.t("tip.retouch.zoomOut")
            ) {
                zoomStepTrigger = (zoomStepTrigger.id + 1, 0.8)
            }

            Text("\(stageZoomPercent)%")
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.primary)
                .frame(minWidth: 46)
                .studioTooltip(l10n.t("tip.retouch.zoomHint"))

            StudioIconButton(
                systemImage: "plus.magnifyingglass",
                label: l10n.t("retouch.zoom.in"),
                tooltip: l10n.t("tip.retouch.zoomIn")
            ) {
                zoomStepTrigger = (zoomStepTrigger.id + 1, 1.25)
            }

            Divider().frame(height: 14).opacity(0.35).padding(.horizontal, 2)

            StudioIconButton(
                systemImage: "1.magnifyingglass",
                label: l10n.t("preview.zoomActual"),
                tooltip: l10n.t("tip.retouch.zoom100")
            ) {
                zoom100Trigger += 1
            }

            StudioIconButton(
                systemImage: "arrow.down.right.and.arrow.up.left",
                label: l10n.t("preview.zoomFit"),
                tooltip: l10n.t("tip.retouch.zoomFit")
            ) {
                zoomFitTrigger += 1
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(StudioTheme.panelBackground(scheme).opacity(0.92))
                .shadow(color: Color.black.opacity(0.4), radius: 10, x: 0, y: 4)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(StudioTheme.strongBorder(scheme), lineWidth: 1)
        )
    }

    private func stagePill(text: String, accent: Bool) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(accent ? StudioTheme.accentCyan : Color.white.opacity(0.9))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule(style: .continuous).fill(Color.black.opacity(0.62)))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(accent ? StudioTheme.accentCyan.opacity(0.5) : Color.white.opacity(0.18), lineWidth: 1)
            )
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 12))
                .foregroundStyle(StudioTheme.approvedGreen)
            Text(l10n.t("retouch.footer.nonDestructiveNote"))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            Button(l10n.t("common.done")) {
                closeStudio()
            }
            .studioTooltip(l10n.t("tip.retouch.done"))

            Button {
                closeStudio()
                DispatchQueue.main.async {
                    store.openBatchExportSheet(applyRetouch: true)
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.up.on.square")
                        .font(.system(size: 11.5))
                    Text(l10n.t("retouch.action.batchExport"))
                }
            }
            .buttonStyle(.bordered)
            .disabled(store.filteredItems.isEmpty || isInpainting)
            .studioTooltip(l10n.t("tip.retouch.batchExport"))

            Button {
                promptSaveSingleRetouched()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 11.5))
                    Text(l10n.t("retouch.action.saveCopy"))
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(workingPreviewCG == nil || isSaving || isInpainting)
            .studioTooltip(l10n.t("tip.retouch.saveCopy"))
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
        .background(StudioTheme.panelBackground(scheme))
    }

    // MARK: - Magic Eraser Execution & History

    private func undoBrushStroke() {
        guard let popped = eraserStrokes.popLast() else { return }
        eraserRedoStack.append(popped)
    }

    private func redoBrushStroke() {
        guard let popped = eraserRedoStack.popLast() else { return }
        eraserStrokes.append(popped)
    }

    private func runMagicEraserInpaint() {
        guard !eraserStrokes.isEmpty else { return }

        isInpainting = true
        eraserErrorMessage = nil
        let strokesSnapshot = eraserStrokes
        let itemSource = currentItem.source
        let existingFullRes = workingFullResCG
        let engine = store.magicEraserEngine
        let loader = store.imageLoader
        let editService = store.editService
        let modelManager = eraserModelManager

        Task {
            do {
                let compiledURL = try await modelManager.ensureCompiledModelURL()

                let sourceFullRes: CGImage
                if let cached = existingFullRes {
                    sourceFullRes = cached
                } else if let loaded = await loader.loadCGImage(for: itemSource, maxPixelSize: nil) {
                    sourceFullRes = loaded
                } else {
                    throw ImageEditError.failedToLoadSource(itemSource)
                }

                let (erasedFull, durationMs, previewCG): (CGImage, Double, CGImage) = try await Task.detached(priority: .userInitiated) {
                    let imgSize = CGSize(width: sourceFullRes.width, height: sourceFullRes.height)
                    guard let maskCG = engine.renderMask(strokes: strokesSnapshot, imageSize: imgSize) else {
                        throw MagicEraserError.emptyMask
                    }
                    let result = try engine.inpaint(image: sourceFullRes, mask: maskCG, compiledModelURL: compiledURL)
                    let preview = editService.resizeIfNeeded(image: result.image, maxEdgePixels: 2048)
                    return (result.image, result.durationMs, preview)
                }.value

                guard !Task.isCancelled else { return }
                erasedFullResUndoStack.append(sourceFullRes)
                if erasedFullResUndoStack.count > 6 {
                    erasedFullResUndoStack.removeFirst()
                }
                erasedFullResRedoStack.removeAll()
                workingFullResCG = erasedFull
                workingPreviewCG = previewCG
                hasAppliedEraser = true
                lastInpaintDurationMs = durationMs
                eraserStrokes.removeAll()
                eraserRedoStack.removeAll()
                isInpainting = false
                scheduleRender(immediate: true)
            } catch {
                guard !Task.isCancelled else { return }
                isInpainting = false
                eraserErrorMessage = error.localizedDescription
            }
        }
    }

    private func undoLastEraseResult() {
        guard let previousFull = erasedFullResUndoStack.popLast() else { return }
        if let current = workingFullResCG {
            erasedFullResRedoStack.append(current)
        }
        workingFullResCG = previousFull
        workingPreviewCG = store.editService.resizeIfNeeded(image: previousFull, maxEdgePixels: 2048)
        hasAppliedEraser = !erasedFullResUndoStack.isEmpty
        eraserStrokes.removeAll()
        eraserRedoStack.removeAll()
        scheduleRender(immediate: true)
    }

    private func redoLastEraseResult() {
        guard let nextFull = erasedFullResRedoStack.popLast() else { return }
        if let current = workingFullResCG {
            erasedFullResUndoStack.append(current)
        }
        workingFullResCG = nextFull
        workingPreviewCG = store.editService.resizeIfNeeded(image: nextFull, maxEdgePixels: 2048)
        hasAppliedEraser = true
        eraserStrokes.removeAll()
        eraserRedoStack.removeAll()
        scheduleRender(immediate: true)
    }

    private func restoreOriginalImage() {
        erasedFullResUndoStack.removeAll()
        erasedFullResRedoStack.removeAll()
        workingFullResCG = nil
        workingPreviewCG = baseOriginalPreviewCG
        hasAppliedEraser = false
        eraserStrokes.removeAll()
        eraserRedoStack.removeAll()
        scheduleRender(immediate: true)
    }

    private func promptImportModelPackage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.prompt = l10n.t("retouch.eraser.importModel")
        if panel.runModal() == .OK, let url = panel.url {
            let ext = url.pathExtension.lowercased()
            if ext == "mlpackage" || ext == "mlmodelc" {
                eraserModelManager.importModelPackage(from: url)
            } else {
                eraserErrorMessage = l10n.t("retouch.eraser.invalidModelFile")
            }
        }
    }

    // MARK: - Helpers & Save Actions

    private func controlCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(StudioTheme.cardBackground(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
        )
    }

    private func navigateItem(delta: Int) {
        guard let idx = currentItemIndex else { return }
        let nextIdx = idx + delta
        guard nextIdx >= 0 && nextIdx < store.filteredItems.count else { return }
        currentItem = store.filteredItems[nextIdx]
    }

    private func commitNewPreset() {
        if retouchStore.saveCurrentAsPreset(named: newPresetName) != nil {
            isAddingPreset = false
            newPresetName = ""
        }
    }

    private func chooseSignatureFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .webP, .tiff, .heic, .jpeg]
        panel.prompt = l10n.t("retouch.signature.chooseFile")

        if panel.runModal() == .OK, let url = panel.url {
            retouchStore.currentRecipe.signature.imagePath = url.path
            retouchStore.currentRecipe.signature.isEnabled = true
            refreshSignatureAsset()
        }
    }

    private func refreshSignatureAsset() {
        guard let path = retouchStore.currentRecipe.signature.imagePath, !path.isEmpty else {
            signatureCG = nil
            tintedSignatureCG = nil
            signaturePreviewNS = nil
            return
        }
        signatureCG = store.retouchEngine.loadTrimmedSignature(atPath: path)
        refreshSignaturePreviewImage()
    }

    private func refreshSignaturePreviewImage() {
        guard let cg = signatureCG else {
            tintedSignatureCG = nil
            signaturePreviewNS = nil
            return
        }
        let tinted: CGImage
        switch retouchStore.currentRecipe.signature.tintMode {
        case .original:
            tinted = cg
        case .white:
            tinted = tintPreviewCG(cg, r: 1, g: 1, b: 1) ?? cg
        case .black:
            tinted = tintPreviewCG(cg, r: 0, g: 0, b: 0) ?? cg
        }
        tintedSignatureCG = tinted
        signaturePreviewNS = NSImage(cgImage: tinted, size: CGSize(width: tinted.width, height: tinted.height))
    }

    private func tintPreviewCG(_ image: CGImage, r: CGFloat, g: CGFloat, b: CGFloat) -> CGImage? {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.clip(to: rect, mask: image)
        ctx.setFillColor(CGColor(colorSpace: cs, components: [r, g, b, 1])!)
        ctx.fill(rect)
        return ctx.makeImage()
    }

    private func loadPreviewSource(for item: MediaItem) async {
        isLoadingImage = true
        workingFullResCG = nil
        erasedFullResUndoStack.removeAll()
        erasedFullResRedoStack.removeAll()
        hasAppliedEraser = false
        eraserStrokes.removeAll()
        eraserRedoStack.removeAll()
        eraserErrorMessage = nil

        let cg = await store.imageLoader.loadCGImage(for: item.source, maxPixelSize: 2048)
        guard !Task.isCancelled else { return }
        self.baseOriginalPreviewCG = cg
        self.workingPreviewCG = cg
        self.processedPreviewCG = cg
        isLoadingImage = false
        scheduleRender(immediate: true)
    }

    private func scheduleRender(immediate: Bool = false) {
        renderTask?.cancel()
        guard let sourceCG = workingPreviewCG else { return }
        let effective = retouchStore.currentRecipe.effectiveAdjustments
        let engine = store.retouchEngine

        if effective.isNeutral {
            processedPreviewCG = sourceCG
            lastRenderDurationMs = 0
            return
        }

        renderTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 14_000_000)
            }
            guard !Task.isCancelled else { return }

            let result: (CGImage, Double) = await Task.detached(priority: .userInitiated) {
                let t0 = CFAbsoluteTimeGetCurrent()
                let outCG = engine.applyAdjustments(effective, to: sourceCG)
                let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
                return (outCG, elapsedMs)
            }.value

            guard !Task.isCancelled else { return }
            self.processedPreviewCG = result.0
            self.lastRenderDurationMs = result.1
        }
    }

    private func promptSaveSingleRetouched() {
        let suggested = store.editService.suggestedEditedCopyURL(for: currentItem, suffix: "_retouched")
        let panel = NSSavePanel()
        panel.directoryURL = suggested.deletingLastPathComponent()
        panel.nameFieldStringValue = suggested.lastPathComponent
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        panel.prompt = l10n.t("retouch.action.saveCopy")

        if panel.runModal() == .OK, let destURL = panel.url {
            isSaving = true
            let item = currentItem
            let recipe = retouchStore.currentRecipe
            let erasedFull = hasAppliedEraser ? workingFullResCG : nil
            Task {
                if let erasedFull {
                    await store.saveRetouchedCGImageAsync(erasedFull, sourceItem: item, recipe: recipe, to: destURL)
                } else {
                    await store.saveRetouchedCopyAsync(of: item, recipe: recipe, to: destURL)
                }
                isSaving = false
            }
        }
    }

    private func promptSaveErasedOnly() {
        guard let erasedFull = workingFullResCG else { return }
        let suggested = store.editService.suggestedEditedCopyURL(for: currentItem, suffix: "_erased")
        let panel = NSSavePanel()
        panel.directoryURL = suggested.deletingLastPathComponent()
        panel.nameFieldStringValue = suggested.lastPathComponent
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        panel.prompt = l10n.t("retouch.eraser.saveErasedOnly")

        if panel.runModal() == .OK, let destURL = panel.url {
            isSaving = true
            let item = currentItem
            Task {
                await store.saveRetouchedCGImageAsync(erasedFull, sourceItem: item, recipe: nil, to: destURL)
                isSaving = false
            }
        }
    }
}
