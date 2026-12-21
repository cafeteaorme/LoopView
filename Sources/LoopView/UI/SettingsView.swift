import AppKit
import SwiftUI

public enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general
    case gestures
    case shortcuts
    case updates
    case about

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .general: return "settings.tab.general"
        case .gestures: return "settings.tab.gestures"
        case .shortcuts: return "settings.tab.shortcuts"
        case .updates: return "settings.tab.updates"
        case .about: return "menu.help.about"
        }
    }

    public var sfSymbolName: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .gestures: return "hand.draw"
        case .shortcuts: return "keyboard"
        case .updates: return "arrow.down.circle"
        case .about: return "info.circle"
        }
    }
}

/// Native 5-tab Studio Settings panel: General, Gestures & Workflow, Customizable Shortcuts, GitHub Updates, and About.
public struct SettingsView: View {
    @ObservedObject public var store: AppStore
    @ObservedObject private var l10n: L10n
    @ObservedObject private var shortcutManager: ShortcutManager
    @ObservedObject private var updateService: UpdateService
    @ObservedObject private var defaultViewer: DefaultViewerService = .shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Namespace private var settingsTabNS

    @State private var selectedTab: SettingsTab
    @State private var recordingAction: ShortcutAction?

    public init(store: AppStore, initialTab: SettingsTab = .general) {
        self.store = store
        self._l10n = ObservedObject(wrappedValue: store.l10n)
        self._shortcutManager = ObservedObject(wrappedValue: store.shortcutManager)
        self._updateService = ObservedObject(wrappedValue: store.updateService)
        self._selectedTab = State(initialValue: initialTab)
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Top Header + Tab Bar
            VStack(spacing: 10) {
                HStack {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(StudioTheme.accentCyan)
                    Text(l10n.t("settings.title"))
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                }

                HStack(spacing: 4) {
                    ForEach(SettingsTab.allCases) { tab in
                        let isSelected = selectedTab == tab
                        Button {
                            recordingAction = nil
                            withAnimation(store.animationsEnabled ? .spring(response: 0.28, dampingFraction: 0.82) : nil) {
                                selectedTab = tab
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: tab.sfSymbolName)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(l10n.t(tab.localizationKey))
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(isSelected ? .white : .secondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 28)
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: [StudioTheme.accentCyan.opacity(0.9), StudioTheme.accentViolet.opacity(0.9)],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        .matchedGeometryEffect(id: "settingsTabPill", in: settingsTabNS)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(StudioTheme.cardBackground(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
                )
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(StudioTheme.panelBackground(scheme))

            Divider().overlay(StudioTheme.subtleBorder(scheme))

            // Active Tab Content
            Group {
                switch selectedTab {
                case .general:
                    generalTab
                case .gestures:
                    gesturesAndWorkflowTab
                case .shortcuts:
                    shortcutsTab
                case .updates:
                    updatesTab
                case .about:
                    aboutTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().overlay(StudioTheme.subtleBorder(scheme))

            // Footer
            HStack {
                if selectedTab == .shortcuts {
                    Button(l10n.t("settings.shortcuts.resetAll")) {
                        recordingAction = nil
                        shortcutManager.resetAll()
                    }
                    .buttonStyle(.bordered)
                    .disabled(shortcutManager.overrides.isEmpty)
                }

                Spacer()

                Button(l10n.t("common.done")) {
                    recordingAction = nil
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(StudioTheme.panelBackground(scheme))
        }
        .frame(width: 640, height: 610)
        .onAppear {
            defaultViewer.refreshStatus()
        }
        .onDisappear {
            recordingAction = nil
        }
    }

    // MARK: - Tab 1: General

    private var generalTab: some View {
        Form {
            Section(l10n.t("settings.section.language")) {
                Picker(
                    l10n.t("settings.language.label"),
                    selection: Binding(
                        get: { store.settings.language },
                        set: { newLang in store.setLanguage(newLang) }
                    )
                ) {
                    ForEach(AppLanguage.allCases) { lang in
                        if lang == .system {
                            Text(l10n.t("settings.language.system")).tag(lang)
                        } else {
                            Text(lang.nativeDisplayName).tag(lang)
                        }
                    }
                }

                Text(l10n.t("settings.language.hint"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section(l10n.t("settings.section.appearance")) {
                Picker(
                    l10n.t("settings.section.appearance"),
                    selection: Binding(
                        get: { store.settings.appearance },
                        set: { newApp in store.setAppearance(newApp) }
                    )
                ) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Text(l10n.t(appearance.localizationKey)).tag(appearance)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Section(l10n.t("settings.section.feedback")) {
                VStack(alignment: .leading, spacing: 3) {
                    Toggle(
                        l10n.t("settings.feedback.soundEffects"),
                        isOn: Binding(
                            get: { store.settings.enableSoundEffects },
                            set: { val in store.updateSettings { $0.enableSoundEffects = val } }
                        )
                    )
                    Text(l10n.t("settings.feedback.soundEffects.desc"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    Text(l10n.t("settings.feedback.soundVolume"))
                        .font(.system(size: 12.5))
                    Slider(
                        value: Binding(
                            get: { store.settings.soundEffectsVolume },
                            set: { val in store.updateSettings { $0.soundEffectsVolume = min(max(val, 0.0), 1.0) } }
                        ),
                        in: 0.0...1.0
                    )
                    .focusable(false)
                    Text("\(Int((store.settings.soundEffectsVolume * 100).rounded()))%")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)

                    Button {
                        SoundEffectService.shared.play(.approve, forcePreview: true)
                    } label: {
                        Label(l10n.t("settings.feedback.soundPreview"), systemImage: "speaker.wave.2.fill")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .disabled(!store.settings.enableSoundEffects)
                .opacity(store.settings.enableSoundEffects ? 1.0 : 0.48)

                VStack(alignment: .leading, spacing: 3) {
                    Toggle(
                        l10n.t("settings.feedback.animations"),
                        isOn: Binding(
                            get: { store.settings.enableUIAnimations },
                            set: { val in store.updateSettings { $0.enableUIAnimations = val } }
                        )
                    )
                    Text(l10n.t("settings.feedback.animations.desc"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Section(l10n.t("settings.section.defaultViewer")) {
                HStack(spacing: 8) {
                    Image(systemName: defaultViewer.isDefaultViewer ? "checkmark.seal.fill" : "photo.on.rectangle.angled")
                        .font(.system(size: 14))
                        .foregroundStyle(defaultViewer.isDefaultViewer ? StudioTheme.approvedGreen : .secondary)
                    Text(
                        l10n.t(
                            defaultViewer.isDefaultViewer
                            ? "settings.defaultViewer.statusDefault"
                            : "settings.defaultViewer.statusNotDefault"
                        )
                    )
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(defaultViewer.isDefaultViewer ? StudioTheme.approvedGreen : .primary)

                    Spacer()

                    if defaultViewer.isApplying {
                        ProgressView()
                            .controlSize(.small)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        Task {
                            let result = await defaultViewer.setLoopViewAsDefault()
                            store.showToast(l10n.t("toast.defaultViewerSet", result.succeeded, result.total))
                        }
                    } label: {
                        Label(l10n.t("settings.defaultViewer.setAsDefault"), systemImage: "checkmark.circle")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(defaultViewer.isApplying)

                    Button {
                        Task {
                            _ = await defaultViewer.restoreSystemPreviewAsDefault()
                            store.showToast(l10n.t("toast.defaultViewerRestored"))
                        }
                    } label: {
                        Label(l10n.t("settings.defaultViewer.restorePreview"), systemImage: "arrow.uturn.backward")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(defaultViewer.isApplying)

                    Spacer()
                }

                Text(l10n.t("settings.defaultViewer.desc"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                if store.settings.favoriteFolders.isEmpty {
                    Text(l10n.t("settings.favorites.empty"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.settings.favoriteFolders) { folder in
                        HStack(spacing: 8) {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(StudioTheme.accentCyan)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(folder.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                Text(folder.path)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            Button {
                                store.removeFavoriteFolder(folder)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(StudioTheme.rejectedRed)
                            }
                            .buttonStyle(.plain)
                            .studioTooltip(l10n.t("browser.favorites.remove"))
                        }
                    }
                }

                Button {
                    store.promptAddFavoriteFolder()
                } label: {
                    Label(l10n.t("browser.favorites.add"), systemImage: "folder.badge.plus")
                }
            } header: {
                Text(l10n.t("settings.section.favorites"))
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 2: Gestures & Workflow

    private var gesturesAndWorkflowTab: some View {
        Form {
            Section(l10n.t("settings.section.gestures")) {
                Picker(
                    l10n.t("settings.gesture.preset"),
                    selection: Binding(
                        get: { store.settings.gesturePreset },
                        set: { preset in store.updateSettings { $0.gesturePreset = preset } }
                    )
                ) {
                    ForEach(GesturePreset.allCases) { preset in
                        Text(l10n.t(preset.localizationKey)).tag(preset)
                    }
                }

                Text(l10n.t(store.settings.gesturePreset.descriptionKey))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                Toggle(
                    l10n.t("settings.gesture.invertZoom"),
                    isOn: Binding(
                        get: { store.settings.invertZoom },
                        set: { val in store.updateSettings { $0.invertZoom = val } }
                    )
                )

                VStack(alignment: .leading, spacing: 3) {
                    Toggle(
                        l10n.t("settings.gesture.twoFingerRotate"),
                        isOn: Binding(
                            get: { store.settings.enableTwoFingerRotate },
                            set: { val in store.updateSettings { $0.enableTwoFingerRotate = val } }
                        )
                    )
                    Text(l10n.t("settings.gesture.twoFingerRotate.desc"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Toggle(
                        l10n.t("settings.gesture.twoFingerDoubleTapRemove"),
                        isOn: Binding(
                            get: { store.settings.enableTwoFingerDoubleTapRemove },
                            set: { val in store.updateSettings { $0.enableTwoFingerDoubleTapRemove = val } }
                        )
                    )
                    Text(l10n.t("settings.gesture.twoFingerDoubleTapRemove.desc"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Section(l10n.t("settings.section.preview")) {
                VStack(alignment: .leading, spacing: 3) {
                    Toggle(
                        l10n.t("settings.preview.openInPreviewMode"),
                        isOn: Binding(
                            get: { store.settings.openImageFilesInPreviewMode },
                            set: { val in store.updateSettings { $0.openImageFilesInPreviewMode = val } }
                        )
                    )
                    Text(l10n.t("settings.preview.openInPreviewMode.desc"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Toggle(
                        l10n.t("settings.preview.autoResizeOnNavigate"),
                        isOn: Binding(
                            get: { store.settings.previewAutoResizeWindowOnNavigate },
                            set: { val in store.updateSettings { $0.previewAutoResizeWindowOnNavigate = val } }
                        )
                    )
                    Text(l10n.t("settings.preview.autoResizeOnNavigate.desc"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Section(l10n.t("settings.section.workflow")) {
                VStack(alignment: .leading, spacing: 3) {
                    Toggle(
                        l10n.t("settings.workflow.autoAdvance"),
                        isOn: Binding(
                            get: { store.settings.autoAdvanceOnReview },
                            set: { val in store.updateSettings { $0.autoAdvanceOnReview = val } }
                        )
                    )
                    Text(l10n.t("settings.workflow.autoAdvance.desc"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Toggle(
                        l10n.t("settings.workflow.restoreSession"),
                        isOn: Binding(
                            get: { store.settings.restoreLastSession },
                            set: { val in store.updateSettings { $0.restoreLastSession = val } }
                        )
                    )
                    Text(l10n.t("settings.workflow.restoreSession.desc"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 3: Customizable Shortcuts (All 28 Actions)

    private var shortcutsTab: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 13))
                        .foregroundStyle(StudioTheme.accentCyan)
                    Text(l10n.t("settings.shortcuts.hint"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(StudioTheme.cardBackground(scheme))
                )

                ForEach(ShortcutCategory.allCases) { category in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(l10n.t(category.localizationKey))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(StudioTheme.accentCyan)
                            .textCase(.uppercase)
                            .padding(.horizontal, 4)

                        VStack(spacing: 0) {
                            let actions = ShortcutAction.actions(in: category)
                            ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
                                ShortcutRecorderRow(
                                    action: action,
                                    shortcutManager: shortcutManager,
                                    l10n: l10n,
                                    recordingAction: $recordingAction
                                )
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)

                                if index < actions.count - 1 {
                                    Divider().overlay(StudioTheme.subtleBorder(scheme))
                                        .padding(.leading, 12)
                                }
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(StudioTheme.cardBackground(scheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
                        )
                    }
                }
            }
            .padding(16)
        }
        .background(StudioTheme.windowBackground(scheme))
    }

    // MARK: - Tab 4: Updates

    private var updatesTab: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                UpdateStatusCardView(updateService: updateService, l10n: l10n)

                VStack(alignment: .leading, spacing: 10) {
                    Text(l10n.t("settings.section.updates"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    Toggle(
                        l10n.t("settings.updates.autoCheck"),
                        isOn: Binding(
                            get: { store.settings.autoCheckUpdates },
                            set: { val in store.updateSettings { $0.autoCheckUpdates = val } }
                        )
                    )

                    Toggle(
                        l10n.t("settings.updates.autoDownload"),
                        isOn: Binding(
                            get: { store.settings.autoDownloadUpdates },
                            set: { val in store.updateSettings { $0.autoDownloadUpdates = val } }
                        )
                    )

                    Divider().overlay(StudioTheme.subtleBorder(scheme))

                    HStack {
                        Text(l10n.t("update.repoLabel"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            updateService.openReleasesPage()
                        } label: {
                            Label("github.com/cafeteaorme/LoopView", systemImage: "arrow.up.forward.square")
                                .font(.system(size: 11.5))
                        }
                        .buttonStyle(.link)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(StudioTheme.cardBackground(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
                )
            }
            .padding(18)
        }
        .background(StudioTheme.windowBackground(scheme))
    }

    // MARK: - Tab 5: About

    private var aboutTab: some View {
        ScrollView(.vertical) {
            VStack(spacing: 16) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 82, height: 82)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: Color.black.opacity(0.35), radius: 12, x: 0, y: 5)
                } else {
                    Image(systemName: "camera.aperture")
                        .font(.system(size: 46, weight: .light))
                        .foregroundStyle(StudioTheme.accentCyan)
                }

                VStack(spacing: 5) {
                    HStack(spacing: 8) {
                        Text(l10n.t("app.name"))
                            .font(.system(size: 22, weight: .bold))
                        Text("v\(updateService.currentVersion)")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(StudioTheme.accentCyan)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(StudioTheme.accentCyan.opacity(0.16)))
                    }

                    Text(l10n.t("app.tagline"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 12) {
                    Button {
                        NSWorkspace.shared.open(UpdateService.repositoryURL)
                    } label: {
                        Label("https://github.com/cafeteaorme/LoopView", systemImage: "link")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.link)

                    Text("GPLv3")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(StudioTheme.elevatedSurface(scheme)))
                }

                UpdateStatusCardView(updateService: updateService, l10n: l10n)
                    .padding(.top, 4)
            }
            .padding(22)
        }
        .background(StudioTheme.windowBackground(scheme))
    }
}
