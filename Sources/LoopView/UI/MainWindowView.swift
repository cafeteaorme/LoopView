import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Primary application window hosting the studio top bar, persistent workspace modes, collapsible inspector, non-blocking loading pill, and floating toasts.
public struct MainWindowView: View {
    @ObservedObject public var store: AppStore
    @ObservedObject private var l10n: L10n
    @ObservedObject private var updateService: UpdateService
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openWindow) private var openWindow
    @Namespace private var modeSwitcherNS

    @State private var keyMonitor: Any?
    @State private var hostingWindow: NSWindow?
    @State private var requestedSettingsTab: SettingsTab = .general
    @State private var isCanvasTabDropTargeted = false

    public init(store: AppStore) {
        self.store = store
        self._l10n = ObservedObject(wrappedValue: store.l10n)
        self._updateService = ObservedObject(wrappedValue: store.updateService)
    }

    public var body: some View {
        VStack(spacing: 0) {
            topStudioToolbar
            Divider().overlay(StudioTheme.subtleBorder(scheme))

            HStack(spacing: 0) {
                ZStack(alignment: .top) {
                    // L11: Keep BrowserView and CanvasWorkspaceView persistently mounted so switching modes
                    // never tears down SingleImageNSView or CanvasNSView image caches!
                    persistentWorkspaceStage
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Scoped non-blocking overlay stack (toast + canvas importing pill) — L13: animation strictly scoped here!
                    VStack(spacing: 8) {
                        if store.isCanvasImporting {
                            importingProgressPill
                                .transition(
                                    store.animationsEnabled
                                    ? .move(edge: .top).combined(with: .opacity)
                                    : .identity
                                )
                        }

                        if let toast = store.toastMessage {
                            toastBanner(message: toast)
                                .transition(
                                    store.animationsEnabled
                                    ? .move(edge: .top).combined(with: .scale(scale: 0.96)).combined(with: .opacity)
                                    : .identity
                                )
                        }
                    }
                    .padding(.top, store.workspaceMode == .canvas ? 14 : 52)
                    .animation(store.animationsEnabled ? .spring(response: 0.28, dampingFraction: 0.78) : nil, value: store.toastMessage)
                    .animation(store.animationsEnabled ? .easeOut(duration: 0.18) : nil, value: store.isCanvasImporting)
                    .zIndex(50)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if store.showInspector {
                    Divider().overlay(StudioTheme.subtleBorder(scheme))
                    InspectorPanelView(store: store)
                        .frame(width: 284)
                        .transition(store.animationsEnabled ? .move(edge: .trailing).combined(with: .opacity) : .identity)
                }
            }
            .animation(store.animationsEnabled ? .spring(response: 0.26, dampingFraction: 0.86) : nil, value: store.showInspector)
        }
        .background(StudioTheme.windowBackground(scheme))
        .background(
            WindowLifecycleAccessor(
                store: store,
                onWindowResolved: { win in
                    if hostingWindow !== win {
                        hostingWindow = win
                    }
                }
            )
            .frame(width: 0, height: 0)
        )
        .sheet(isPresented: $store.showSettingsSheet) {
            SettingsView(store: store, initialTab: requestedSettingsTab)
                .preferredColorScheme(resolvedColorScheme)
        }
        .sheet(isPresented: $store.showHelpGuideSheet) {
            HelpGuideView(store: store) {
                requestedSettingsTab = .shortcuts
                store.showSettingsSheet = true
            }
            .preferredColorScheme(resolvedColorScheme)
        }
        .sheet(isPresented: $store.showAboutUpdateSheet) {
            AboutAndUpdateSheet(store: store)
                .preferredColorScheme(resolvedColorScheme)
        }
        // B5: Item-bound sheet guarantees zero-content blocking sheets can NEVER attach!
        .sheet(item: $store.cropTargetItem) { item in
            CropAndSaveSheet(store: store, item: item)
                .preferredColorScheme(resolvedColorScheme)
        }
        .sheet(isPresented: $store.showBatchExportSheet) {
            BatchExportSheet(store: store)
                .preferredColorScheme(resolvedColorScheme)
        }
        .onAppear {
            installKeyboardMonitor()
        }
        .onDisappear {
            removeKeyboardMonitor()
        }
    }

    // MARK: - Persistent Workspace Stage (L11)

    private var persistentWorkspaceStage: some View {
        ZStack {
            BrowserView(store: store)
                .opacity(store.workspaceMode == .browser ? 1 : 0)
                .allowsHitTesting(store.workspaceMode == .browser)
                .zIndex(store.workspaceMode == .browser ? 2 : 0)

            CanvasWorkspaceView(store: store)
                .opacity(store.workspaceMode == .canvas ? 1 : 0)
                .allowsHitTesting(store.workspaceMode == .canvas)
                .zIndex(store.workspaceMode == .canvas ? 2 : 0)

            if store.workspaceMode == .compare {
                CompareWorkspaceView(store: store)
                    .zIndex(2)
            }
        }
    }

    // MARK: - Top Studio Toolbar

    private var topStudioToolbar: some View {
        HStack(spacing: 10) {
            // Left: Open Folder & Open Archive
            HStack(spacing: 4) {
                StudioIconButton(
                    systemImage: "folder.badge.plus",
                    label: l10n.t("toolbar.openFolder"),
                    showTitle: true
                ) {
                    store.promptOpenFolder()
                }

                StudioIconButton(
                    systemImage: "doc.zipper",
                    label: l10n.t("toolbar.openArchive"),
                    showTitle: true
                ) {
                    store.promptOpenArchive()
                }
            }

            Divider()
                .frame(height: 18)
                .opacity(0.45)

            // Quick cross-mode actions
            HStack(spacing: 4) {
                StudioIconButton(
                    systemImage: "rectangle.stack.badge.plus",
                    label: l10n.t("toolbar.sendToCanvas"),
                    isDisabled: store.selectedItems.isEmpty
                ) {
                    store.sendSelectedToCanvas()
                }

                StudioIconButton(
                    systemImage: "rectangle.split.2x1",
                    label: l10n.t("toolbar.compareSelected"),
                    isDisabled: store.filteredItems.count < 1
                ) {
                    store.compareSelectedItems()
                }

                StudioIconButton(
                    systemImage: "square.and.arrow.up",
                    label: l10n.t("toolbar.export"),
                    isDisabled: store.filteredItems.isEmpty
                ) {
                    store.showBatchExportSheet = true
                }
            }

            Spacer(minLength: 12)

            // Center: Segmented Workspace Mode Switcher with matchedGeometryEffect sliding pill + Canvas Drop Target
            HStack(spacing: 2) {
                ForEach(AppWorkspaceMode.allCases) { mode in
                    let isSelected = store.workspaceMode == mode
                    let isDropHighlight = mode == .canvas && isCanvasTabDropTargeted
                    let modeButton = Button {
                        withAnimation(store.animationsEnabled ? .spring(response: 0.28, dampingFraction: 0.82) : nil) {
                            store.workspaceMode = mode
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode.sfSymbolName)
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(l10n.t(mode.localizationKey))
                                .font(.system(size: 12, weight: (isSelected || isDropHighlight) ? .semibold : .medium))
                        }
                        .foregroundStyle((isSelected || isDropHighlight) ? Color.white : Color.secondary)
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background {
                            if isDropHighlight {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [StudioTheme.accentCyan, StudioTheme.accentViolet],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                            } else if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [StudioTheme.accentCyan.opacity(0.9), StudioTheme.accentViolet.opacity(0.9)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .matchedGeometryEffect(id: "workspaceModePill", in: modeSwitcherNS)
                            }
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(isDropHighlight ? Color.white.opacity(0.85) : Color.clear, lineWidth: 1.5)
                        )
                    }
                    .buttonStyle(.plain)

                    if mode == .canvas {
                        modeButton
                            .onDrop(of: [.utf8PlainText, .plainText, .fileURL], isTargeted: $isCanvasTabDropTargeted) { providers in
                                DropURLHelper.handleCanvasDrop(providers: providers, store: store, switchToCanvas: false)
                            }
                    } else {
                        modeButton
                    }
                }
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(StudioTheme.cardBackground(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
            )

            Spacer(minLength: 12)

            // Right: Update pill (when ready/available) + Studio Tools + Help + Settings
            HStack(spacing: 4) {
                updateToolbarBadge

                StudioIconButton(
                    systemImage: store.settings.alwaysOnTop ? "pin.fill" : "pin",
                    label: l10n.t("toolbar.alwaysOnTop"),
                    isActive: store.settings.alwaysOnTop
                ) {
                    store.toggleAlwaysOnTop()
                }

                StudioIconButton(
                    systemImage: "circle.lefthalf.filled",
                    label: l10n.t("toolbar.grayscale"),
                    isActive: store.isGrayscalePreview
                ) {
                    store.toggleGrayscale()
                }

                StudioIconButton(
                    systemImage: "eyedropper",
                    label: l10n.t("toolbar.eyedropper"),
                    isActive: store.isColorPickerActive
                ) {
                    store.toggleColorPicker()
                }

                Divider()
                    .frame(height: 18)
                    .opacity(0.45)

                StudioIconButton(
                    systemImage: "sidebar.right",
                    label: l10n.t("toolbar.inspector"),
                    isActive: store.showInspector
                ) {
                    store.showInspector.toggle()
                }

                StudioIconButton(
                    systemImage: "questionmark.circle",
                    label: l10n.t("toolbar.help"),
                    isActive: store.showHelpGuideSheet
                ) {
                    store.showHelpGuideSheet = true
                }

                StudioIconButton(
                    systemImage: "gearshape",
                    label: l10n.t("toolbar.settings")
                ) {
                    requestedSettingsTab = .general
                    store.showSettingsSheet = true
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(StudioTheme.panelBackground(scheme))
    }

    @ViewBuilder
    private var updateToolbarBadge: some View {
        switch updateService.state {
        case .readyToInstall(_, let release, _):
            Button {
                store.showAboutUpdateSheet = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(l10n.t("update.badge.new", release.version))
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(StudioTheme.approvedGreen)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(
                    Capsule(style: .continuous)
                        .fill(StudioTheme.approvedGreen.opacity(0.16))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(StudioTheme.approvedGreen.opacity(0.45), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .help(l10n.t("toolbar.updates"))
        case .available(let release):
            Button {
                store.showAboutUpdateSheet = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 11, weight: .semibold))
                    Text(l10n.t("update.badge.new", release.version))
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(StudioTheme.accentCyan)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(
                    Capsule(style: .continuous)
                        .fill(StudioTheme.accentCyan.opacity(0.15))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(StudioTheme.accentCyan.opacity(0.45), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .help(l10n.t("toolbar.updates"))
        default:
            EmptyView()
        }
    }

    // MARK: - Non-Blocking Canvas Importing Pill & Toast Banner

    private var importingProgressPill: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(store.loadingMessage ?? l10n.t("canvas.importing"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule(style: .continuous)
                .fill(StudioTheme.elevatedSurface(scheme))
                .shadow(color: Color.black.opacity(0.32), radius: 10, x: 0, y: 4)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(StudioTheme.accentCyan.opacity(0.5), lineWidth: 1)
        )
        .allowsHitTesting(false)
    }

    private func toastBanner(message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(StudioTheme.accentCyan)

            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)

            if store.toastCanUndo || store.toastUndoAction != nil {
                Button(store.toastUndoLabel ?? l10n.t("common.undo")) {
                    store.performToastUndo()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(StudioTheme.accentCyan)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(
                    Capsule().fill(StudioTheme.accentCyan.opacity(0.18))
                )
                .overlay(
                    Capsule().strokeBorder(StudioTheme.accentCyan.opacity(0.4), lineWidth: 1)
                )
            }

            Button {
                store.dismissToast()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(l10n.t("common.close"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            Capsule(style: .continuous)
                .fill(StudioTheme.elevatedSurface(scheme))
                .shadow(color: Color.black.opacity(0.32), radius: 12, x: 0, y: 6)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(StudioTheme.strongBorder(scheme), lineWidth: 1)
        )
    }

    private var resolvedColorScheme: ColorScheme? {
        switch store.settings.appearance {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }

    // MARK: - Dynamic ShortcutManager Keyboard Monitor (Zero-Beep & Per-Window Isolated)

    private func installKeyboardMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak store] event in
            guard let store else { return event }
            return handleKeyEvent(event, store: store)
        }
    }

    private func removeKeyboardMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func handleKeyEvent(_ event: NSEvent, store: AppStore) -> NSEvent? {
        // Only handle key events targeting THIS window (essential for multi-window Cmd+N isolation)
        if let myWindow = hostingWindow {
            guard event.window === myWindow else { return event }
        } else if let keyWin = NSApp.keyWindow, event.window !== keyWin {
            return event
        }

        // Never hijack typing in modal sheets
        if store.showSettingsSheet || store.cropTargetItem != nil || store.showBatchExportSheet
            || store.showHelpGuideSheet || store.showAboutUpdateSheet {
            return event
        }

        // B2: Only bail out for genuinely EDITABLE text fields (never read-only Inspector selectable Text!)
        let responder = event.window?.firstResponder ?? NSApp.keyWindow?.firstResponder
        if let tv = responder as? NSTextView, tv.isEditable {
            return event
        }

        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])

        // B1: Escape cleanly dismisses Quick Peek, Eyedropper, or expanded Browser full-preview (ZERO beep!)
        if event.keyCode == 53 && mods.isEmpty {
            if store.canvasQuickPeekItemID != nil {
                store.dismissCanvasQuickPeek()
                return nil
            }
            if store.isColorPickerActive {
                store.isColorPickerActive = false
                return nil
            }
            if store.workspaceMode == .browser && store.isSinglePreviewExpanded {
                withAnimation(store.animationsEnabled ? .spring(response: 0.24, dampingFraction: 0.86) : nil) {
                    store.isSinglePreviewExpanded = false
                }
                return nil
            }
            return nil
        }

        // CRITICAL Canvas safety: Cmd+Delete in Canvas removes selected canvas items ONLY (never reaches Browser Trash menu!)
        if store.workspaceMode == .canvas && mods == .command && (event.keyCode == 51 || event.keyCode == 117) {
            if !store.selectedCanvasItemIDs.isEmpty {
                store.removeSelectedCanvasItems()
            }
            return nil
        }

        // Cmd+A: Select All in Browser or Canvas mode (consume cleanly in Compare too so it never beeps)
        if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "a" {
            if store.workspaceMode == .browser && !store.filteredItems.isEmpty {
                store.selectAllFiltered()
            } else if store.workspaceMode == .canvas && !store.board.items.isEmpty {
                store.selectedCanvasItemIDs = Set(store.board.items.map(\.id))
            }
            return nil
        }

        // In Canvas mode, if CanvasNSView is first responder and bare Space is pressed
        // while Space is bound to Quick Peek, let CanvasNSView distinguish Space+drag pan vs tap Quick Peek.
        if store.workspaceMode == .canvas,
           event.keyCode == 49,
           mods.isEmpty,
           let resp = responder,
           String(describing: type(of: resp)) == "CanvasNSView" {
            return event
        }

        // Compute allowed ShortcutActions for the current workspace mode
        var allowed: Set<ShortcutAction> = [
            .modeBrowser, .modeCanvas, .modeCompare,
            .toggleInspector, .toggleGrayscale, .toggleColorPicker, .toggleAlwaysOnTop,
            .showHelpGuide, .newWindow, .checkForUpdates
        ]

        switch store.workspaceMode {
        case .browser:
            allowed.formUnion([
                .prevImage, .nextImage, .toggleBrowserFullPreview,
                .markApproved, .markMaybe, .markRejected,
                .rate0, .rate1, .rate2, .rate3, .rate4, .rate5,
                .moveToTrash, .sendToCanvas, .compareSelected
            ])
        case .canvas:
            allowed.formUnion([
                .canvasFitScene, .canvasGridArrange, .canvasNormalizeSize,
                .canvasRemoveSelected, .canvasQuickPeek
            ])
        case .compare:
            break
        }

        // B3: Whenever a bound shortcut matches, ALWAYS consume (return nil) even if action is a no-op -> ZERO system beep!
        if let action = store.shortcutManager.matchAction(for: event, allowedActions: allowed) {
            dispatchShortcutAction(action, store: store)
            return nil
        }

        // Secondary convenience in Browser mode: Up/Down arrows navigate prev/next if unbound
        if store.workspaceMode == .browser && mods.isEmpty {
            if event.keyCode == 126 {
                store.selectPreviousItem()
                return nil
            } else if event.keyCode == 125 {
                store.selectNextItem()
                return nil
            }
        }

        // Secondary convenience in Compare mode: F resets view
        if store.workspaceMode == .compare && mods.isEmpty,
           event.charactersIgnoringModifiers?.lowercased() == "f" {
            store.compareResetViewTrigger += 1
            return nil
        }

        return event
    }

    private func dispatchShortcutAction(_ action: ShortcutAction, store: AppStore) {
        switch action {
        case .modeBrowser:
            store.workspaceMode = .browser
        case .modeCanvas:
            store.workspaceMode = .canvas
        case .modeCompare:
            store.workspaceMode = .compare
        case .prevImage:
            store.selectPreviousItem()
        case .nextImage:
            store.selectNextItem()
        case .toggleBrowserFullPreview:
            guard store.activeItem != nil else { return }
            withAnimation(store.animationsEnabled ? .spring(response: 0.24, dampingFraction: 0.86) : nil) {
                store.isSinglePreviewExpanded.toggle()
            }
        case .markApproved:
            guard !store.selectedItems.isEmpty else { return }
            store.setReviewStatus(.approved)
        case .markMaybe:
            guard !store.selectedItems.isEmpty else { return }
            store.setReviewStatus(.maybe)
        case .markRejected:
            guard !store.selectedItems.isEmpty else { return }
            store.setReviewStatus(.rejected)
        case .rate0:
            guard !store.selectedItems.isEmpty else { return }
            store.setRating(0)
        case .rate1:
            guard !store.selectedItems.isEmpty else { return }
            store.setRating(1)
        case .rate2:
            guard !store.selectedItems.isEmpty else { return }
            store.setRating(2)
        case .rate3:
            guard !store.selectedItems.isEmpty else { return }
            store.setRating(3)
        case .rate4:
            guard !store.selectedItems.isEmpty else { return }
            store.setRating(4)
        case .rate5:
            guard !store.selectedItems.isEmpty else { return }
            store.setRating(5)
        case .moveToTrash:
            guard store.workspaceMode == .browser, !store.selectedItems.isEmpty else { return }
            store.recycleSelectedToTrash()
        case .sendToCanvas:
            guard !store.selectedItems.isEmpty else { return }
            store.sendSelectedToCanvas()
        case .compareSelected:
            guard !store.filteredItems.isEmpty else { return }
            store.compareSelectedItems()
        case .canvasFitScene:
            store.triggerCanvasFitScene()
        case .canvasGridArrange:
            guard !store.board.items.isEmpty else { return }
            store.arrangeCanvasGrid()
        case .canvasNormalizeSize:
            guard store.board.items.count >= 2 else { return }
            store.normalizeSelectedCanvasItems(.area)
        case .canvasRemoveSelected:
            guard !store.selectedCanvasItemIDs.isEmpty else { return }
            store.removeSelectedCanvasItems()
        case .canvasQuickPeek:
            guard !store.board.items.isEmpty else { return }
            store.toggleCanvasQuickPeek()
        case .toggleInspector:
            store.showInspector.toggle()
        case .toggleGrayscale:
            store.toggleGrayscale()
        case .toggleColorPicker:
            store.toggleColorPicker()
        case .toggleAlwaysOnTop:
            store.toggleAlwaysOnTop()
        case .showHelpGuide:
            store.showHelpGuideSheet = true
        case .newWindow:
            openWindow(id: "workspace")
        case .checkForUpdates:
            store.showAboutUpdateSheet = true
            store.updateService.checkForUpdates(silent: false)
        }
    }
}

// MARK: - Window Lifecycle & Session Frame Accessor

private struct WindowLifecycleAccessor: NSViewRepresentable {
    let store: AppStore
    let onWindowResolved: (NSWindow) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store, onWindowResolved: onWindowResolved)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            if let window = view.window {
                context.coordinator.attach(to: window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onWindowResolved = onWindowResolved
        DispatchQueue.main.async {
            if let window = nsView.window {
                context.coordinator.attach(to: window)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        let store: AppStore
        var onWindowResolved: (NSWindow) -> Void
        private weak var attachedWindow: NSWindow?
        private var observers: [NSObjectProtocol] = []
        private var frameSaveTask: Task<Void, Never>?
        private var didRestoreFrame = false
        private var didClearInitialFocus = false

        init(store: AppStore, onWindowResolved: @escaping (NSWindow) -> Void) {
            self.store = store
            self.onWindowResolved = onWindowResolved
        }

        func attach(to window: NSWindow) {
            onWindowResolved(window)
            guard attachedWindow !== window else { return }
            detach()
            attachedWindow = window

            window.level = store.settings.alwaysOnTop ? .floating : .normal

            if !didClearInitialFocus {
                didClearInitialFocus = true
                DispatchQueue.main.async { [weak window] in
                    if let win = window, let tv = win.firstResponder as? NSTextView, tv.isEditable {
                        win.makeFirstResponder(nil)
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak window] in
                    if let win = window, let tv = win.firstResponder as? NSTextView, tv.isEditable {
                        win.makeFirstResponder(nil)
                    }
                }
            }

            if store.isPrimaryWindow && !didRestoreFrame && store.settings.restoreLastSession,
               let savedFrame = store.savedWindowFrame(),
               savedFrame.width >= 900, savedFrame.height >= 560 {
                let onAnyScreen = NSScreen.screens.contains { $0.visibleFrame.intersects(savedFrame) }
                if onAnyScreen {
                    didRestoreFrame = true
                    window.setFrame(savedFrame, display: true)
                }
            }

            guard store.isPrimaryWindow else { return }

            let nc = NotificationCenter.default
            observers.append(
                nc.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self, weak window] _ in
                    guard let frame = window?.frame else { return }
                    Task { @MainActor in
                        self?.scheduleFrameSave(frame)
                    }
                }
            )
            observers.append(
                nc.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak self, weak window] _ in
                    guard let frame = window?.frame else { return }
                    Task { @MainActor in
                        self?.scheduleFrameSave(frame)
                    }
                }
            )
        }

        private func scheduleFrameSave(_ frame: CGRect) {
            frameSaveTask?.cancel()
            frameSaveTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled, let self else { return }
                self.store.saveWindowFrame(frame)
            }
        }

        private func detach() {
            frameSaveTask?.cancel()
            for obs in observers {
                NotificationCenter.default.removeObserver(obs)
            }
            observers.removeAll()
        }

        deinit {
            for obs in observers {
                NotificationCenter.default.removeObserver(obs)
            }
        }
    }
}
