import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Primary application window hosting the studio top bar, persistent sleep-aware workspaces,
/// collapsible inspector, decoupled HUD/Toast overlay, Canvas Pure Fullscreen mode, and Large Folder Guard sheet.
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

    private var isPureCanvasFullscreenActive: Bool {
        !store.isPreviewMode && store.workspaceMode == .canvas && store.isCanvasPureFullscreen
    }

    public var body: some View {
        ZStack(alignment: .top) {
            // Layer 1: Full Studio Workspace (Toolbar + Stage + Inspector)
            // Kept at its exact layout dimensions while Preview Mode overlays it so
            // entering/exiting Preview Mode NEVER resizes BrowserGrid or breaks Masonry columns!
            VStack(spacing: 0) {
                if !isPureCanvasFullscreenActive {
                    topStudioToolbar
                    Divider().overlay(StudioTheme.subtleBorder(scheme))
                }

                HStack(spacing: 0) {
                    persistentWorkspaceStage
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if store.showInspector && !isPureCanvasFullscreenActive {
                        Divider().overlay(StudioTheme.subtleBorder(scheme))
                        InspectorPanelView(store: store)
                            .frame(width: 284)
                            .transition(store.animationsEnabled ? .move(edge: .trailing).combined(with: .opacity) : .identity)
                    }
                }
                .animation(store.animationsEnabled ? .spring(response: 0.26, dampingFraction: 0.86) : nil, value: store.showInspector)
            }
            .opacity(store.isPreviewMode ? 0 : 1)
            .allowsHitTesting(!store.isPreviewMode)
            .environment(\.studioTooltipsEnabled, !store.isPreviewMode)

            // Layer 2: Edge-to-Edge Instant Lightbox Preview Mode
            if store.isPreviewMode {
                PreviewModeView(store: store)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .zIndex(10)
                    .transition(store.animationsEnabled ? .opacity : .identity)
            }

            // Layer 3: Decoupled high-frequency HUD/Toast overlay (never rebuilds MainWindowView on toast/import changes!)
            StudioHUDToastOverlay(
                hudState: store.hudState,
                store: store,
                topPadding: store.isPreviewMode ? 66 : (isPureCanvasFullscreenActive ? 54 : (store.workspaceMode == .canvas ? 14 : 52))
            )
            .zIndex(50)
        }
        .animation(store.animationsEnabled ? .easeOut(duration: 0.14) : nil, value: store.isPreviewMode)
        .onChange(of: store.isPreviewMode) { _, _ in
            StudioTooltipManager.shared.hide()
        }
        .onChange(of: store.workspaceMode) { _, _ in
            StudioTooltipManager.shared.hide()
        }
        .background(StudioTheme.windowBackground(scheme))
        .background(
            WindowLifecycleAccessor(
                store: store,
                isPureFullscreen: isPureCanvasFullscreenActive,
                isPreviewMode: store.isPreviewMode,
                previewOrigin: store.previewOrigin,
                aspectFitTrigger: store.previewAspectFitTrigger,
                closeWindowTrigger: store.previewCloseWindowTrigger,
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
        .sheet(item: $store.cropTargetItem) { item in
            CropAndSaveSheet(store: store, item: item)
                .preferredColorScheme(resolvedColorScheme)
        }
        .sheet(isPresented: $store.showBatchExportSheet) {
            BatchExportSheet(store: store)
                .preferredColorScheme(resolvedColorScheme)
        }
        .sheet(item: $store.pendingLargeFolderAlert) { summary in
            LargeFolderGuardSheet(summary: summary, store: store)
                .preferredColorScheme(resolvedColorScheme)
        }
        .sheet(item: $store.renameTargetItem) { item in
            RenameItemSheet(store: store, item: item)
                .preferredColorScheme(resolvedColorScheme)
        }
        .onAppear {
            installKeyboardMonitor()
        }
        .onDisappear {
            removeKeyboardMonitor()
        }
    }

    // MARK: - Persistent Sleep-Aware Workspace Stage

    private var persistentWorkspaceStage: some View {
        let studioVisible = !store.isPreviewMode
        return ZStack {
            BrowserView(store: store, isActive: studioVisible && store.workspaceMode == .browser)
                .opacity((studioVisible && store.workspaceMode == .browser) ? 1 : 0)
                .allowsHitTesting(studioVisible && store.workspaceMode == .browser)
                .environment(\.studioTooltipsEnabled, studioVisible && store.workspaceMode == .browser)
                .zIndex((studioVisible && store.workspaceMode == .browser) ? 2 : 0)

            CanvasWorkspaceView(store: store, isActive: studioVisible && store.workspaceMode == .canvas)
                .opacity((studioVisible && store.workspaceMode == .canvas) ? 1 : 0)
                .allowsHitTesting(studioVisible && store.workspaceMode == .canvas)
                .environment(\.studioTooltipsEnabled, studioVisible && store.workspaceMode == .canvas)
                .zIndex((studioVisible && store.workspaceMode == .canvas) ? 2 : 0)

            if studioVisible && store.workspaceMode == .compare {
                CompareWorkspaceView(store: store, isActive: true)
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
                    tooltip: l10n.t("tip.toolbar.openFolder"),
                    showTitle: true
                ) {
                    store.promptOpenFolder()
                }

                StudioIconButton(
                    systemImage: "doc.zipper",
                    label: l10n.t("toolbar.openArchive"),
                    tooltip: l10n.t("tip.toolbar.openArchive"),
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
                    tooltip: l10n.t("tip.toolbar.sendToCanvas"),
                    isDisabled: store.selectedItems.isEmpty
                ) {
                    store.sendSelectedToCanvas()
                }

                StudioIconButton(
                    systemImage: "rectangle.split.2x1",
                    label: l10n.t("toolbar.compareSelected"),
                    tooltip: l10n.t("tip.toolbar.compareSelected"),
                    isDisabled: store.filteredItems.count < 1
                ) {
                    store.compareSelectedItems()
                }

                StudioIconButton(
                    systemImage: "wand.and.stars",
                    label: l10n.t("toolbar.retouch"),
                    tooltip: l10n.t("tip.toolbar.retouch"),
                    isDisabled: store.inspectedMediaItem == nil && store.activeItem == nil && store.filteredItems.isEmpty
                ) {
                    store.openRetouchSheet()
                }

                StudioIconButton(
                    systemImage: "square.and.arrow.up",
                    label: l10n.t("toolbar.export"),
                    tooltip: l10n.t("tip.toolbar.export"),
                    isDisabled: store.filteredItems.isEmpty
                ) {
                    store.openBatchExportSheet(applyRetouch: false)
                }
            }

            Spacer(minLength: 12)

            // Center: Zero-Lag Segmented Workspace Mode Switcher (0ms state flip, pill-only sliding animation!)
            HStack(spacing: 2) {
                ForEach(AppWorkspaceMode.allCases) { mode in
                    let isSelected = store.workspaceMode == mode
                    let isDropHighlight = mode == .canvas && isCanvasTabDropTargeted
                    let modeButton = Button {
                        store.workspaceMode = mode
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
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .studioTooltip(l10n.t("tip.mode.\(mode.rawValue)"))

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
            .animation(store.animationsEnabled ? .spring(response: 0.24, dampingFraction: 0.84) : nil, value: store.workspaceMode)

            Spacer(minLength: 12)

            // Right: Update pill (when ready/available) + Studio Tools + Help + Settings
            HStack(spacing: 4) {
                updateToolbarBadge

                StudioIconButton(
                    systemImage: store.settings.alwaysOnTop ? "pin.fill" : "pin",
                    label: l10n.t("toolbar.alwaysOnTop"),
                    tooltip: l10n.t("tip.toolbar.alwaysOnTop"),
                    isActive: store.settings.alwaysOnTop
                ) {
                    store.toggleAlwaysOnTop()
                }

                StudioIconButton(
                    systemImage: "circle.lefthalf.filled",
                    label: l10n.t("toolbar.grayscale"),
                    tooltip: l10n.t("tip.toolbar.grayscale"),
                    isActive: store.isGrayscalePreview
                ) {
                    store.toggleGrayscale()
                }

                StudioIconButton(
                    systemImage: "eyedropper",
                    label: l10n.t("toolbar.eyedropper"),
                    tooltip: l10n.t("tip.toolbar.eyedropper"),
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
                    tooltip: l10n.t("tip.toolbar.inspector"),
                    isActive: store.showInspector
                ) {
                    store.showInspector.toggle()
                }

                StudioIconButton(
                    systemImage: "questionmark.circle",
                    label: l10n.t("toolbar.help"),
                    tooltip: l10n.t("tip.toolbar.help"),
                    isActive: store.showHelpGuideSheet
                ) {
                    store.showHelpGuideSheet = true
                }

                StudioIconButton(
                    systemImage: "gearshape",
                    label: l10n.t("toolbar.settings"),
                    tooltip: l10n.t("tip.toolbar.settings")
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .studioTooltip(l10n.t("toolbar.updates"))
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .studioTooltip(l10n.t("toolbar.updates"))
        default:
            EmptyView()
        }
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
        if let myWindow = hostingWindow {
            // Also guard child sheet windows (Settings/Crop/BatchExport/Help/About) against unhandled bare-key NSBeep
            // when not editing a TextField and not actively recording a keyboard shortcut.
            if event.window?.sheetParent === myWindow {
                if KeyCaptureNSView.isCapturing { return event }
                let sheetResponder = event.window?.firstResponder
                if let tv = sheetResponder as? NSTextView, tv.isEditable {
                    return event
                }
                let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
                // Allow Esc (53), Return (36), Enter (76), Tab (48) to drive sheet dialogs normally;
                // swallow other unhandled bare keys so dragging a Slider / clicking a Button never NSBeeps!
                if mods.intersection([.command, .control]).isEmpty,
                   event.keyCode != 53, event.keyCode != 36, event.keyCode != 76, event.keyCode != 48 {
                    return nil
                }
                return event
            }
            guard event.window === myWindow else { return event }
        } else if let keyWin = NSApp.keyWindow, event.window !== keyWin {
            return event
        }

        if store.showSettingsSheet || store.cropTargetItem != nil || store.renameTargetItem != nil || store.showBatchExportSheet
            || store.showHelpGuideSheet || store.showAboutUpdateSheet || store.pendingLargeFolderAlert != nil {
            return event
        }

        let responder = event.window?.firstResponder ?? NSApp.keyWindow?.firstResponder
        if let tv = responder as? NSTextView, tv.isEditable {
            return event
        }

        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])

        // Dedicated Instant Lightbox Preview Mode key handling (zero NSBeep!)
        if store.isPreviewMode {
            return handlePreviewModeKeyEvent(event, mods: mods, store: store)
        }

        // Escape priority: Quick Peek -> Eyedropper -> Canvas Pure Fullscreen -> Browser Expanded Preview
        if event.keyCode == 53 && mods.isEmpty {
            if store.canvasQuickPeekItemID != nil {
                store.dismissCanvasQuickPeek()
                return nil
            }
            if store.isColorPickerActive {
                store.isColorPickerActive = false
                return nil
            }
            if store.workspaceMode == .canvas && store.isCanvasPureFullscreen {
                store.exitCanvasPureFullscreen()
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

        // CRITICAL Canvas safety: Cmd+Delete in Canvas removes selected canvas items ONLY;
        // in Browser/Compare, intercept silently even when empty/archive so disabled menu item NEVER NSBeeps!
        if mods == .command && (event.keyCode == 51 || event.keyCode == 117) {
            if store.workspaceMode == .canvas {
                if !store.selectedCanvasItemIDs.isEmpty {
                    store.removeSelectedCanvasItems()
                }
            } else if store.workspaceMode == .browser {
                if !store.selectedItems.isEmpty && !store.isArchiveContainer {
                    store.recycleSelectedToTrash()
                }
            }
            return nil
        }

        // Cmd+Z / Cmd+Shift+Z: handle cleanly without letting disabled menu items trigger NSBeep!
        if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "z" {
            if store.workspaceMode == .canvas {
                store.undoCanvas()
            } else {
                store.undoLastFileOperation()
            }
            return nil
        }
        if mods == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
            if store.workspaceMode == .canvas && store.canRedoCanvas {
                store.redoCanvas()
            }
            return nil
        }

        // Cmd+A: Select All in Browser or Canvas mode (silent no-op in Compare -> zero NSBeep)
        if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "a" {
            if store.workspaceMode == .browser && !store.filteredItems.isEmpty {
                store.selectAllFiltered()
            } else if store.workspaceMode == .canvas && !store.board.items.isEmpty {
                store.selectedCanvasItemIDs = Set(store.board.items.map(\.id))
            }
            return nil
        }

        // Let CanvasNSView distinguish Space+drag pan vs quick-tap Space Quick Peek when focused
        if store.workspaceMode == .canvas,
           event.keyCode == 49,
           mods.isEmpty,
           let resp = responder,
           String(describing: type(of: resp)) == "CanvasNSView" {
            return event
        }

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
                .canvasRemoveSelected, .canvasQuickPeek, .toggleCanvasPureFullscreen
            ])
        case .compare:
            break
        }

        if let action = store.shortcutManager.matchAction(for: event, allowedActions: allowed) {
            dispatchShortcutAction(action, store: store)
            return nil
        }

        if store.workspaceMode == .browser && mods.isEmpty {
            if event.keyCode == 126 {
                store.selectPreviousItem()
                return nil
            } else if event.keyCode == 125 {
                store.selectNextItem()
                return nil
            }
        }

        // Cmd+= / Cmd++ / Cmd+-: Smooth Apple Photos spring zoom in Browser split preview
        if store.workspaceMode == .browser && mods == .command {
            let ch = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if ch == "=" || ch == "+" {
                store.triggerPreviewZoomIn()
                return nil
            }
            if ch == "-" {
                store.triggerPreviewZoomOut()
                return nil
            }
        }

        // F2: Inline Rename active image (non-archive)
        if event.keyCode == 120 && mods.isEmpty && store.workspaceMode == .browser {
            store.openRenameSheet()
            return nil
        }

        // H / V / Z in Browser split preview: Flip Horizontal, Flip Vertical, Loupe Magnifier
        if store.workspaceMode == .browser && mods.isEmpty, let ch = event.charactersIgnoringModifiers?.lowercased() {
            if ch == "h" {
                store.togglePreviewFlipHorizontal()
                return nil
            }
            if ch == "v" {
                store.togglePreviewFlipVertical()
                return nil
            }
            if ch == "z" {
                store.togglePreviewLoupe()
                return nil
            }
        }

        if store.workspaceMode == .compare && mods.isEmpty,
           event.charactersIgnoringModifiers?.lowercased() == "f" {
            store.compareResetViewTrigger += 1
            return nil
        }

        // Zero-Beep Iron Rule: after clicking any Button or dragging any Slider, firstResponder may be
        // an NSSlider/NSButton/NSHostingView instead of our AppKit canvas views. Swallow unhandled bare
        // (non-Cmd/non-Ctrl) keys here so AppKit's responder chain NEVER triggers macOS NSBeep!
        if mods.intersection([.command, .control]).isEmpty {
            return nil
        }

        return event
    }

    private func handlePreviewModeKeyEvent(
        _ event: NSEvent,
        mods: NSEvent.ModifierFlags,
        store: AppStore
    ) -> NSEvent? {
        // Esc: Slideshow stop -> Loupe off -> Eyedropper off -> Info HUD off -> exit Preview Mode
        if event.keyCode == 53 && mods.isEmpty {
            if store.isSlideshowRunning {
                store.stopSlideshow()
            } else if store.previewLoupeActive {
                store.previewLoupeActive = false
            } else if store.isColorPickerActive {
                store.isColorPickerActive = false
            } else if store.showPreviewInfoHUD {
                store.showPreviewInfoHUD = false
            } else {
                store.exitPreviewMode()
            }
            return nil
        }

        // F2: Rename active image cleanly from Preview Mode
        if event.keyCode == 120 && mods.isEmpty {
            store.stopSlideshow()
            store.openRenameSheet()
            return nil
        }

        // Tab: expand smoothly into full Studio Workspace
        if event.keyCode == 48 && mods.isEmpty {
            store.expandPreviewToWorkspace()
            return nil
        }

        // Arrow navigation
        if mods.isEmpty {
            switch event.keyCode {
            case 123, 126: // Left / Up
                store.stopSlideshow()
                store.selectPreviousItem()
                return nil
            case 124, 125: // Right / Down
                store.stopSlideshow()
                store.selectNextItem()
                return nil
            case 49: // Space: toggle animation play/pause if animated, otherwise toggle 100% <-> Fit
                if store.hudState.animationFrameCount > 1 {
                    store.animationTogglePlayTrigger += 1
                } else {
                    store.previewToggle100Trigger += 1
                }
                return nil
            default:
                break
            }
        }

        // Cmd+Delete: move current image to Trash (never in archives)
        if mods == .command && (event.keyCode == 51 || event.keyCode == 117) {
            if !store.selectedItems.isEmpty && !store.isArchiveContainer {
                store.recycleSelectedToTrash()
            }
            return nil
        }

        // Cmd+0: Fit to Window; Cmd+=/Cmd++: Spring Zoom In; Cmd+-: Spring Zoom Out
        if mods == .command, let ch = event.charactersIgnoringModifiers?.lowercased() {
            if ch == "0" {
                store.previewResetFitTrigger += 1
                return nil
            }
            if ch == "=" || ch == "+" {
                store.triggerPreviewZoomIn()
                return nil
            }
            if ch == "-" {
                store.triggerPreviewZoomOut()
                return nil
            }
        }

        // Cmd+N: new independent window
        if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "n" {
            openWindow(id: "workspace")
            return nil
        }

        // Shift+0 or Option+0 clears rating to 0
        if (mods == .shift || mods == .option), event.charactersIgnoringModifiers == "0" {
            if !store.selectedItems.isEmpty {
                store.setRating(0)
            }
            return nil
        }

        // '?' Help Guide
        if (event.characters == "?" && mods.intersection([.command, .option, .control]).isEmpty) {
            store.showHelpGuideSheet = true
            return nil
        }

        if mods.isEmpty, let ch = event.charactersIgnoringModifiers?.lowercased() {
            switch ch {
            case "i":
                store.showPreviewInfoHUD.toggle()
                return nil
            case "f":
                store.showPreviewFilmstrip.toggle()
                return nil
            case "0":
                store.previewResetFitTrigger += 1
                return nil
            case "[":
                store.previewRotateCCWTrigger += 1
                return nil
            case "]":
                store.previewRotateCWTrigger += 1
                return nil
            case "p":
                if !store.selectedItems.isEmpty { store.setReviewStatus(.approved) }
                return nil
            case "u":
                if !store.selectedItems.isEmpty { store.setReviewStatus(.maybe) }
                return nil
            case "x":
                if !store.selectedItems.isEmpty { store.setReviewStatus(.rejected) }
                return nil
            case "1", "2", "3", "4", "5":
                if !store.selectedItems.isEmpty, let rating = Int(ch) {
                    store.setRating(rating)
                }
                return nil
            case "c":
                if !store.selectedItems.isEmpty { store.sendSelectedToCanvas() }
                return nil
            case "g":
                store.toggleGrayscale()
                return nil
            case "e":
                store.toggleColorPicker()
                return nil
            case "t":
                store.toggleAlwaysOnTop()
                return nil
            case "h":
                store.togglePreviewFlipHorizontal()
                return nil
            case "v":
                store.togglePreviewFlipVertical()
                return nil
            case "z":
                store.togglePreviewLoupe()
                return nil
            case "s":
                store.toggleSlideshow()
                return nil
            default:
                // Consume all unhandled bare keys in Preview Mode -> ZERO NSBeep!
                return nil
            }
        }

        // Allow Cmd/Ctrl system shortcuts (Cmd+W, Cmd+Q, Cmd+O, Cmd+,) to pass through cleanly
        if mods.intersection([.command, .control]).isEmpty {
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
        case .toggleCanvasPureFullscreen:
            store.toggleCanvasPureFullscreen()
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

// MARK: - Decoupled HUD / Toast Overlay (Zero MainWindowView Rebuilds!)

private struct StudioHUDToastOverlay: View {
    @ObservedObject var hudState: LiveHUDState
    let store: AppStore
    let topPadding: CGFloat
    @ObservedObject private var l10n: L10n
    @Environment(\.colorScheme) private var scheme

    init(hudState: LiveHUDState, store: AppStore, topPadding: CGFloat) {
        self.hudState = hudState
        self.store = store
        self.topPadding = topPadding
        self._l10n = ObservedObject(wrappedValue: store.l10n)
    }

    var body: some View {
        VStack(spacing: 8) {
            if hudState.isCanvasImporting {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(hudState.loadingMessage ?? l10n.t("canvas.importing"))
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
                .transition(store.animationsEnabled ? .move(edge: .top).combined(with: .opacity) : .identity)
            }

            if let message = hudState.toastMessage {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(StudioTheme.accentCyan)

                    Text(message)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    if hudState.toastCanUndo || hudState.toastUndoAction != nil {
                        Button(hudState.toastUndoLabel ?? l10n.t("common.undo")) {
                            store.performToastUndo()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StudioTheme.accentCyan)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(StudioTheme.accentCyan.opacity(0.18)))
                        .overlay(Capsule().strokeBorder(StudioTheme.accentCyan.opacity(0.4), lineWidth: 1))
                        .contentShape(Rectangle())
                    }

                    Button {
                        store.dismissToast()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .studioTooltip(l10n.t("common.close"))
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
                .transition(
                    store.animationsEnabled
                    ? .move(edge: .top).combined(with: .scale(scale: 0.96)).combined(with: .opacity)
                    : .identity
                )
            }
        }
        .padding(.top, topPadding)
        .animation(store.animationsEnabled ? .spring(response: 0.28, dampingFraction: 0.78) : nil, value: hudState.toastMessage)
        .animation(store.animationsEnabled ? .easeOut(duration: 0.18) : nil, value: hudState.isCanvasImporting)
    }
}

// MARK: - Large / Huge Recursive Folder Guard Sheet

private struct LargeFolderGuardSheet: View {
    let summary: FolderScanSummary
    @ObservedObject var store: AppStore
    @ObservedObject private var l10n: L10n
    @Environment(\.colorScheme) private var scheme

    init(summary: FolderScanSummary, store: AppStore) {
        self.summary = summary
        self.store = store
        self._l10n = ObservedObject(wrappedValue: store.l10n)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(StudioTheme.maybeAmber.opacity(0.18))
                        .frame(width: 40, height: 40)
                    Image(systemName: "folder.badge.questionmark")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(StudioTheme.maybeAmber)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(l10n.t("folderGuard.title"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(summary.rootURL.lastPathComponent)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
            }
            .padding(18)
            .background(StudioTheme.panelBackground(scheme))

            Divider().overlay(StudioTheme.subtleBorder(scheme))

            VStack(alignment: .leading, spacing: 14) {
                Text(
                    l10n.t(
                        summary.targetMode == .canvas ? "folderGuard.canvasMessage" : "folderGuard.browserMessage",
                        summary.totalImageCount,
                        summary.subdirectoryCount,
                        summary.formattedTotalSize
                    )
                )
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 8) {
                    if summary.totalImageCount > summary.recommendedCap {
                        guardChoiceButton(
                            title: l10n.t("folderGuard.loadCapped", summary.recommendedCap),
                            symbol: "bolt.fill",
                            prominent: true
                        ) {
                            store.resolveLargeFolderAlert(.loadCapped(summary.recommendedCap))
                        }
                    }

                    if summary.hasSubdirectories && summary.topLevelImageCount > 0 {
                        guardChoiceButton(
                            title: l10n.t("folderGuard.topLevelOnly", summary.topLevelImageCount),
                            symbol: "folder",
                            prominent: false
                        ) {
                            store.resolveLargeFolderAlert(.topLevelOnly)
                        }
                    }

                    guardChoiceButton(
                        title: l10n.t("folderGuard.loadAll", summary.totalImageCount),
                        symbol: "square.stack.3d.up",
                        prominent: summary.totalImageCount <= summary.recommendedCap
                    ) {
                        store.resolveLargeFolderAlert(.loadAll)
                    }
                }
            }
            .padding(18)

            Divider().overlay(StudioTheme.subtleBorder(scheme))

            HStack {
                Spacer()
                Button(l10n.t("common.cancel")) {
                    store.resolveLargeFolderAlert(.cancel)
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(StudioTheme.panelBackground(scheme))
        }
        .frame(width: 460)
    }

    private func guardChoiceButton(title: String, symbol: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .opacity(0.65)
            }
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        prominent
                        ? LinearGradient(
                            colors: [StudioTheme.accentCyan.opacity(0.92), StudioTheme.accentViolet.opacity(0.92)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        : LinearGradient(
                            colors: [StudioTheme.cardBackground(scheme), StudioTheme.cardBackground(scheme)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(prominent ? Color.clear : StudioTheme.strongBorder(scheme), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioPressButtonStyle(animationsEnabled: store.animationsEnabled))
    }
}

// MARK: - Window Lifecycle, Native Fullscreen Sync & Session Frame Accessor

private struct WindowLifecycleAccessor: NSViewRepresentable {
    let store: AppStore
    let isPureFullscreen: Bool
    let isPreviewMode: Bool
    let previewOrigin: PreviewEntryOrigin
    let aspectFitTrigger: Int
    let closeWindowTrigger: Int
    let onWindowResolved: (NSWindow) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store, onWindowResolved: onWindowResolved)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            if let window = view.window {
                context.coordinator.attach(to: window)
                context.coordinator.syncWindowState(
                    isPureFullscreen: isPureFullscreen,
                    isPreviewMode: isPreviewMode,
                    previewOrigin: previewOrigin,
                    aspectFitTrigger: aspectFitTrigger,
                    closeWindowTrigger: closeWindowTrigger
                )
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onWindowResolved = onWindowResolved
        DispatchQueue.main.async {
            if let window = nsView.window {
                context.coordinator.attach(to: window)
                context.coordinator.syncWindowState(
                    isPureFullscreen: isPureFullscreen,
                    isPreviewMode: isPreviewMode,
                    previewOrigin: previewOrigin,
                    aspectFitTrigger: aspectFitTrigger,
                    closeWindowTrigger: closeWindowTrigger
                )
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
        private var lastSyncedPureFullscreen = false
        private var lastAspectFitTrigger = -1
        private var lastCloseWindowTrigger = -1
        private var wasInPreviewMode = false
        private var wasFinderPreview = false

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

            // Skip saved studio frame restoration if cold-launching straight into Finder Preview Mode
            if store.isPrimaryWindow && !didRestoreFrame && !store.isPreviewMode && store.settings.restoreLastSession,
               let savedFrame = store.savedWindowFrame(),
               savedFrame.width >= 900, savedFrame.height >= 560 {
                let onAnyScreen = NSScreen.screens.contains { $0.visibleFrame.intersects(savedFrame) }
                if onAnyScreen {
                    didRestoreFrame = true
                    window.setFrame(savedFrame, display: true)
                }
            }

            let nc = NotificationCenter.default
            observers.append(
                nc.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        self?.lastSyncedPureFullscreen = false
                        self?.store.exitCanvasPureFullscreen()
                    }
                }
            )

            guard store.isPrimaryWindow else { return }

            observers.append(
                nc.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self, weak window] _ in
                    guard let win = window, !win.styleMask.contains(.fullScreen) else { return }
                    let frame = win.frame
                    Task { @MainActor in
                        guard let self, !self.store.isPreviewMode else { return }
                        self.scheduleFrameSave(frame)
                    }
                }
            )
            observers.append(
                nc.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak self, weak window] _ in
                    guard let win = window, !win.styleMask.contains(.fullScreen) else { return }
                    let frame = win.frame
                    Task { @MainActor in
                        guard let self, !self.store.isPreviewMode else { return }
                        self.scheduleFrameSave(frame)
                    }
                }
            )
        }

        func syncWindowState(
            isPureFullscreen: Bool,
            isPreviewMode: Bool,
            previewOrigin: PreviewEntryOrigin,
            aspectFitTrigger: Int,
            closeWindowTrigger: Int
        ) {
            guard let window = attachedWindow else { return }

            // 1. Close window request (Finder Preview Esc)
            if lastCloseWindowTrigger == -1 {
                lastCloseWindowTrigger = closeWindowTrigger
            } else if closeWindowTrigger != lastCloseWindowTrigger {
                lastCloseWindowTrigger = closeWindowTrigger
                window.performClose(nil)
                return
            }

            // 2. Native macOS Fullscreen sync for Canvas Pure Fullscreen
            if isPureFullscreen != lastSyncedPureFullscreen {
                lastSyncedPureFullscreen = isPureFullscreen
                let currentlyFullScreen = window.styleMask.contains(.fullScreen)
                if isPureFullscreen && !currentlyFullScreen {
                    window.toggleFullScreen(nil)
                } else if !isPureFullscreen && currentlyFullScreen {
                    window.toggleFullScreen(nil)
                }
            }

            // 3. Preview Mode minSize & Expand-to-Workspace frame transition
            if isPreviewMode {
                window.minSize = NSSize(width: 420, height: 320)
                if previewOrigin == .finderLaunch {
                    wasFinderPreview = true
                }
            } else if wasInPreviewMode {
                window.minSize = NSSize(width: 1020, height: 660)
                if wasFinderPreview && !window.styleMask.contains(.fullScreen) {
                    wasFinderPreview = false
                    if window.frame.width < 1280 || window.frame.height < 780 {
                        expandWindowForStudio(window)
                    }
                }
            }
            wasInPreviewMode = isPreviewMode

            // 4. Aspect-Ratio-Fitted Window Resize on Finder launch / optional navigate
            if lastAspectFitTrigger == -1 {
                lastAspectFitTrigger = aspectFitTrigger
                if isPreviewMode && previewOrigin == .finderLaunch && aspectFitTrigger > 0 {
                    applyAspectFittedWindowFrame(window)
                }
            } else if aspectFitTrigger != lastAspectFitTrigger {
                lastAspectFitTrigger = aspectFitTrigger
                if isPreviewMode && previewOrigin == .finderLaunch {
                    applyAspectFittedWindowFrame(window)
                }
            }
        }

        private func applyAspectFittedWindowFrame(_ window: NSWindow) {
            guard !window.styleMask.contains(.fullScreen) else { return }
            let screenFrame = (window.screen ?? NSScreen.main)?.visibleFrame
                ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            let imgSize = store.activeItem?.pixelSize ?? CGSize(width: 1200, height: 800)
            let targetSize = AppStore.computeAspectFittedWindowSize(imageSize: imgSize, visibleFrame: screenFrame)
            let originX = screenFrame.origin.x + (screenFrame.width - targetSize.width) * 0.5
            let originY = screenFrame.origin.y + (screenFrame.height - targetSize.height) * 0.5
            let targetFrame = CGRect(x: originX.rounded(), y: originY.rounded(), width: targetSize.width, height: targetSize.height)
            window.minSize = NSSize(width: 420, height: 320)
            window.setFrame(targetFrame, display: true, animate: store.animationsEnabled)
        }

        private func expandWindowForStudio(_ window: NSWindow) {
            let screenFrame = (window.screen ?? NSScreen.main)?.visibleFrame
                ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            let targetFrame: CGRect
            if let saved = store.savedWindowFrame(),
               saved.width >= 1020, saved.height >= 660,
               NSScreen.screens.contains(where: { $0.visibleFrame.intersects(saved) }) {
                targetFrame = saved
            } else {
                let w = min(1360, screenFrame.width * 0.92)
                let h = min(840, screenFrame.height * 0.90)
                let x = screenFrame.origin.x + (screenFrame.width - w) * 0.5
                let y = screenFrame.origin.y + (screenFrame.height - h) * 0.5
                targetFrame = CGRect(x: x.rounded(), y: y.rounded(), width: w.rounded(), height: h.rounded())
            }
            window.setFrame(targetFrame, display: true, animate: store.animationsEnabled)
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
