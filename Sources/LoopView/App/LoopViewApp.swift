import AppKit
import LoopViewCore
import SwiftUI

// MARK: - Focused Window Store Key (Multi-Window Menu Bar Routing)

private struct ActiveAppStoreKey: FocusedValueKey {
    typealias Value = AppStore
}

extension FocusedValues {
    var activeAppStore: AppStore? {
        get { self[ActiveAppStoreKey.self] }
        set { self[ActiveAppStoreKey.self] = newValue }
    }
}

/// Allocates `AppStore.shared` for the primary window and fresh independent `AppStore` instances for additional `Cmd+N` windows.
@MainActor
private enum WindowStoreAllocator {
    private static var hasClaimedPrimary = false

    static func makeWindowStore() -> AppStore {
        if !hasClaimedPrimary {
            hasClaimedPrimary = true
            return AppStore.shared
        }
        return AppStore(isPrimaryWindow: false)
    }

    static func releaseIfPrimary(_ store: AppStore) {
        if store === AppStore.shared {
            hasClaimedPrimary = false
        }
    }
}

// MARK: - App Delegate

@MainActor
final class LoopViewAppDelegate: NSObject, NSApplicationDelegate {
    private var observers: [NSObjectProtocol] = []
    private var pendingOpenURLs: [URL] = []
    private var didFinishLaunching = false
    private var didReceiveExternalOpenURL = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        didFinishLaunching = true

        applyAppearance(SettingsStore.shared.settings.appearance)
        applyAlwaysOnTop(SettingsStore.shared.settings.alwaysOnTop)

        let nc = NotificationCenter.default
        observers.append(
            nc.addObserver(forName: .looopWindowAppearanceDidChange, object: nil, queue: .main) { [weak self] note in
                let passed = note.object as? AppAppearance
                Task { @MainActor in
                    self?.applyAppearance(passed ?? SettingsStore.shared.settings.appearance)
                }
            }
        )
        observers.append(
            nc.addObserver(forName: .looopAlwaysOnTopDidChange, object: nil, queue: .main) { [weak self] note in
                let passed = note.object as? Bool
                Task { @MainActor in
                    self?.applyAlwaysOnTop(passed ?? SettingsStore.shared.settings.alwaysOnTop)
                }
            }
        )
        observers.append(
            nc.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.applyAlwaysOnTop(SettingsStore.shared.settings.alwaysOnTop)
                    self?.applyAppearance(SettingsStore.shared.settings.appearance)
                }
            }
        )
        observers.append(
            nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.applyAlwaysOnTop(SettingsStore.shared.settings.alwaysOnTop)
                }
            }
        )

        // Handle explicit Finder / CLI launch URLs first; otherwise restore last session if enabled
        var openedExplicitLaunchContent = false
        if !pendingOpenURLs.isEmpty {
            let urls = pendingOpenURLs
            pendingOpenURLs.removeAll()
            didReceiveExternalOpenURL = true
            AppStore.shared.openURLs(urls)
            openedExplicitLaunchContent = true
        } else {
            let cliURLs = parseCommandLineFileURLs()
            if !cliURLs.isEmpty {
                didReceiveExternalOpenURL = true
                AppStore.shared.openURLs(cliURLs)
                openedExplicitLaunchContent = true
            }
        }

        if !openedExplicitLaunchContent {
            // Brief 150ms yield so macOS Finder `open -a` Apple Events (`application(_:open:)`)
            // arriving right after launch win cleanly over session restore without racing.
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard let self, !self.didReceiveExternalOpenURL else { return }
                AppStore.shared.restoreLastSessionIfNeeded(skipIfContentLoaded: true)
            }
        }

        // Silent background update check after launch settles
        if SettingsStore.shared.settings.autoCheckUpdates {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                UpdateService.shared.checkForUpdates(silent: true)
            }
        }

        DispatchQueue.main.async {
            self.applyAppearance(SettingsStore.shared.settings.appearance)
            self.applyAlwaysOnTop(SettingsStore.shared.settings.alwaysOnTop)
            NSApp.activate(ignoringOtherApps: true)
            for window in NSApp.windows where window.canBecomeMain {
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        didReceiveExternalOpenURL = true
        if didFinishLaunching {
            AppStore.shared.openURLs(urls)
            NSApp.activate(ignoringOtherApps: true)
            for window in NSApp.windows where window.canBecomeMain {
                window.makeKeyAndOrderFront(nil)
            }
        } else {
            pendingOpenURLs.append(contentsOf: urls)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func applyAppearance(_ appearance: AppAppearance) {
        let nsAppearance: NSAppearance?
        switch appearance {
        case .dark:
            nsAppearance = NSAppearance(named: .darkAqua)
        case .light:
            nsAppearance = NSAppearance(named: .aqua)
        case .system:
            nsAppearance = nil
        }
        NSApp.appearance = nsAppearance
        for window in NSApp.windows {
            window.appearance = nsAppearance
        }
    }

    private func applyAlwaysOnTop(_ enabled: Bool) {
        let targetLevel: NSWindow.Level = enabled ? .floating : .normal
        for window in NSApp.windows where window.canBecomeMain {
            if window.level != targetLevel {
                window.level = targetLevel
            }
        }
    }

    private func parseCommandLineFileURLs() -> [URL] {
        let fm = FileManager.default
        var results: [URL] = []
        for arg in CommandLine.arguments.dropFirst() {
            if arg.hasPrefix("-") { continue }
            let expanded = (arg as NSString).expandingTildeInPath
            if fm.fileExists(atPath: expanded) {
                results.append(URL(fileURLWithPath: expanded))
            }
        }
        return results
    }
}

// MARK: - Multi-Window Host View

private struct WorkspaceWindowHost: View {
    @StateObject private var store: AppStore
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var settingsStore = SettingsStore.shared

    init() {
        _store = StateObject(wrappedValue: WindowStoreAllocator.makeWindowStore())
    }

    var body: some View {
        MainWindowView(store: store)
            .environmentObject(store)
            .environmentObject(l10n)
            .focusedSceneValue(\.activeAppStore, store)
            .preferredColorScheme(resolvedColorScheme)
            .frame(minWidth: 1020, minHeight: 660)
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            .onDisappear {
                WindowStoreAllocator.releaseIfPrimary(store)
            }
    }

    private var resolvedColorScheme: ColorScheme? {
        switch settingsStore.settings.appearance {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

// MARK: - Main App Entry

@main
struct LoopViewApp: App {
    @NSApplicationDelegateAdaptor(LoopViewAppDelegate.self) private var appDelegate
    @StateObject private var l10n = L10n.shared
    @StateObject private var settingsStore = SettingsStore.shared

    var body: some Scene {
        WindowGroup(l10n.t("app.name"), id: "workspace") {
            WorkspaceWindowHost()
        }
        .handlesExternalEvents(matching: [])
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .defaultSize(width: 1380, height: 860)
        .commands {
            LoopViewCommands(l10n: l10n)
        }

        Settings {
            SettingsView(store: AppStore.shared)
                .environmentObject(AppStore.shared)
                .environmentObject(l10n)
                .preferredColorScheme(resolvedColorScheme)
        }
    }

    private var resolvedColorScheme: ColorScheme? {
        switch settingsStore.settings.appearance {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

// MARK: - Native Menu Bar Commands (Active-Window Routed)

struct LoopViewCommands: Commands {
    @FocusedValue(\.activeAppStore) private var focusedStore
    @ObservedObject var l10n: L10n
    @Environment(\.openWindow) private var openWindow

    private var store: AppStore {
        focusedStore ?? AppStore.shared
    }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(l10n.t("menu.help.about")) {
                store.showAboutUpdateSheet = true
            }

            Button(l10n.t("menu.help.checkUpdates")) {
                store.showAboutUpdateSheet = true
                UpdateService.shared.checkForUpdates(silent: false)
            }
            .keyboardShortcut("u", modifiers: [.command, .option])
        }

        CommandGroup(replacing: .newItem) {
            Button(l10n.t("menu.file.newWindow")) {
                openWindow(id: "workspace")
            }
            .keyboardShortcut("n", modifiers: [.command])

            Divider()

            Button(l10n.t("menu.file.openFolder")) {
                store.promptOpenFolder()
            }
            .keyboardShortcut("o", modifiers: [.command])

            Button(l10n.t("menu.file.openArchive")) {
                store.promptOpenArchive()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Divider()

            Button(l10n.t("menu.file.newBoard")) {
                store.newEmptyBoard()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button(l10n.t("menu.file.openBoard")) {
                store.promptOpenBoard()
            }
            .keyboardShortcut("o", modifiers: [.command, .option])
        }

        CommandGroup(replacing: .saveItem) {
            Button(l10n.t("menu.file.saveBoard")) {
                store.saveBoard()
            }
            .keyboardShortcut("s", modifiers: [.command])

            Button(l10n.t("menu.file.saveBoardAs")) {
                store.promptSaveBoard()
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])

            Divider()

            Button(l10n.t("menu.file.batchExport")) {
                store.showBatchExportSheet = true
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(store.filteredItems.isEmpty)
        }

        CommandGroup(replacing: .undoRedo) {
            Button(l10n.t("canvas.toolbar.undo")) {
                if store.workspaceMode == .canvas {
                    store.undoCanvas()
                } else {
                    store.undoLastFileOperation()
                }
            }
            .keyboardShortcut("z", modifiers: [.command])

            Button(l10n.t("canvas.toolbar.redo")) {
                if store.workspaceMode == .canvas {
                    store.redoCanvas()
                }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(store.workspaceMode != .canvas || !store.canRedoCanvas)
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button(l10n.t("browser.selection.selectAll")) {
                if store.workspaceMode == .browser {
                    store.selectAllFiltered()
                } else if store.workspaceMode == .canvas {
                    store.selectedCanvasItemIDs = Set(store.board.items.map(\.id))
                }
            }
            .keyboardShortcut("a", modifiers: [.command])
            .disabled(
                (store.workspaceMode == .browser && store.filteredItems.isEmpty) ||
                (store.workspaceMode == .canvas && store.board.items.isEmpty) ||
                store.workspaceMode == .compare
            )
        }

        CommandMenu(l10n.t("menu.view")) {
            Button(l10n.t("mode.browser")) {
                store.workspaceMode = .browser
            }
            .keyboardShortcut("1", modifiers: [.command])

            Button(l10n.t("mode.canvas")) {
                store.workspaceMode = .canvas
            }
            .keyboardShortcut("2", modifiers: [.command])

            Button(l10n.t("mode.compare")) {
                store.workspaceMode = .compare
            }
            .keyboardShortcut("3", modifiers: [.command])

            Divider()

            Button(l10n.t("menu.view.toggleInspector")) {
                store.showInspector.toggle()
            }
            .keyboardShortcut("i", modifiers: [.command])

            Button(l10n.t("menu.view.toggleGrayscale")) {
                store.toggleGrayscale()
            }
            .keyboardShortcut("g", modifiers: [.command])

            Button(l10n.t("menu.view.toggleEyedropper")) {
                store.toggleColorPicker()
            }
            .keyboardShortcut("e", modifiers: [.command])

            Button(l10n.t("menu.view.toggleAlwaysOnTop")) {
                store.toggleAlwaysOnTop()
            }
            .keyboardShortcut("t", modifiers: [.command])

            Divider()

            Button(l10n.t("menu.view.toggleGrid")) {
                store.updateSettings { $0.showCanvasGrid.toggle() }
            }

            Button(l10n.t("menu.view.fitScene")) {
                if store.workspaceMode == .canvas {
                    store.triggerCanvasFitScene()
                } else if store.workspaceMode == .compare {
                    store.compareResetViewTrigger += 1
                }
            }
            .keyboardShortcut("0", modifiers: [.command])
        }

        CommandMenu(l10n.t("menu.review")) {
            Button(l10n.t("menu.review.approve")) {
                store.setReviewStatus(.approved)
            }
            .keyboardShortcut("p", modifiers: [.command, .option])
            .disabled(store.selectedItems.isEmpty)

            Button(l10n.t("menu.review.reject")) {
                store.setReviewStatus(.rejected)
            }
            .keyboardShortcut("x", modifiers: [.command, .option])
            .disabled(store.selectedItems.isEmpty)

            Button(l10n.t("menu.review.maybe")) {
                store.setReviewStatus(.maybe)
            }
            .keyboardShortcut("m", modifiers: [.command, .option])
            .disabled(store.selectedItems.isEmpty)

            Button(l10n.t("menu.review.clearStatus")) {
                store.setReviewStatus(.none)
            }
            .disabled(store.selectedItems.isEmpty)

            Divider()

            Menu(l10n.t("menu.review.rate")) {
                ForEach(0...5, id: \.self) { star in
                    Button("\(star)") {
                        store.setRating(star)
                    }
                }
            }
            .disabled(store.selectedItems.isEmpty)

            Divider()

            Button(l10n.t("menu.review.moveToTrash")) {
                store.recycleSelectedToTrash()
            }
            .keyboardShortcut(.delete, modifiers: [.command])
            .disabled(store.selectedItems.isEmpty)
        }

        CommandGroup(replacing: .help) {
            Button(l10n.t("menu.help.guide")) {
                store.showHelpGuideSheet = true
            }

            Button(l10n.t("menu.help.checkUpdates")) {
                store.showAboutUpdateSheet = true
                UpdateService.shared.checkForUpdates(silent: false)
            }
        }
    }
}
