import SwiftUI

enum HelpGuideTab: String, CaseIterable, Identifiable {
    case trackpad
    case workflow
    case shortcuts

    var id: String { rawValue }

    var localizationKey: String {
        "help.tab.\(rawValue)"
    }

    var sfSymbolName: String {
        switch self {
        case .trackpad: return "hand.draw"
        case .workflow: return "sparkles.rectangle.stack"
        case .shortcuts: return "keyboard"
        }
    }
}

/// Built-in User Guide, Magic Trackpad Gestures reference, and live Dynamic Shortcuts Cheat Sheet.
public struct HelpGuideView: View {
    @ObservedObject public var store: AppStore
    @ObservedObject private var l10n: L10n
    @ObservedObject private var shortcutManager: ShortcutManager
    public var onOpenShortcutSettings: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Namespace private var helpTabNS
    @State private var activeTab: HelpGuideTab = .trackpad

    public init(store: AppStore, onOpenShortcutSettings: @escaping () -> Void) {
        self.store = store
        self._l10n = ObservedObject(wrappedValue: store.l10n)
        self._shortcutManager = ObservedObject(wrappedValue: store.shortcutManager)
        self.onOpenShortcutSettings = onOpenShortcutSettings
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(StudioTheme.subtleBorder(scheme))

            Group {
                switch activeTab {
                case .trackpad:
                    trackpadGesturesTab
                case .workflow:
                    workflowGuideTab
                case .shortcuts:
                    dynamicShortcutsTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StudioTheme.windowBackground(scheme))

            Divider().overlay(StudioTheme.subtleBorder(scheme))

            footerBar
        }
        .frame(width: 740, height: 580)
    }

    // MARK: - Header & Tabs

    private var headerBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [StudioTheme.accentCyan.opacity(0.24), StudioTheme.accentViolet.opacity(0.24)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 34, height: 34)
                    Image(systemName: "questionmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(StudioTheme.accentCyan)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t("help.title"))
                        .font(.system(size: 15.5, weight: .semibold))
                    Text(l10n.t("help.subtitle"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }

            HStack(spacing: 4) {
                ForEach(HelpGuideTab.allCases) { tab in
                    let isSelected = activeTab == tab
                    Button {
                        withAnimation(store.animationsEnabled ? .spring(response: 0.28, dampingFraction: 0.82) : nil) {
                            activeTab = tab
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.sfSymbolName)
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(l10n.t(tab.localizationKey))
                                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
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
                                    .matchedGeometryEffect(id: "helpTabPill", in: helpTabNS)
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
        .padding(.vertical, 14)
        .background(StudioTheme.panelBackground(scheme))
    }

    // MARK: - Tab 1: Magic Trackpad Gestures

    private var trackpadGesturesTab: some View {
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return ScrollView(.vertical) {
            LazyVGrid(columns: columns, spacing: 12) {
                guideCard(
                    symbol: "hand.point.up.left.fill",
                    accent: StudioTheme.accentCyan,
                    title: l10n.t("help.trackpad.pan.title"),
                    description: l10n.t("help.trackpad.pan.desc")
                )
                guideCard(
                    symbol: "arrow.up.left.and.arrow.down.right",
                    accent: StudioTheme.accentViolet,
                    title: l10n.t("help.trackpad.zoom.title"),
                    description: l10n.t("help.trackpad.zoom.desc")
                )
                guideCard(
                    symbol: "arrow.left.and.right",
                    accent: StudioTheme.accentCyan,
                    title: l10n.t("help.trackpad.swipe.title"),
                    description: l10n.t("help.trackpad.swipe.desc")
                )
                guideCard(
                    symbol: "rotate.right",
                    accent: StudioTheme.maybeAmber,
                    title: l10n.t("help.trackpad.rotate.title"),
                    description: l10n.t("help.trackpad.rotate.desc")
                )
                guideCard(
                    symbol: "minus.rectangle.fill",
                    accent: StudioTheme.rejectedRed,
                    title: l10n.t("help.trackpad.doubleTapRemove.title"),
                    description: l10n.t("help.trackpad.doubleTapRemove.desc")
                )
                guideCard(
                    symbol: "eye.fill",
                    accent: StudioTheme.approvedGreen,
                    title: l10n.t("help.trackpad.quickPeek.title"),
                    description: l10n.t("help.trackpad.quickPeek.desc")
                )
            }
            .padding(18)
        }
    }

    // MARK: - Tab 2: Quick Start Workflow

    private var workflowGuideTab: some View {
        ScrollView(.vertical) {
            VStack(spacing: 12) {
                workflowRowCard(
                    symbol: "checkmark.circle.fill",
                    accent: StudioTheme.approvedGreen,
                    title: l10n.t("help.workflow.review.title"),
                    description: l10n.t("help.workflow.review.desc"),
                    badges: [
                        shortcutManager.combo(for: .markApproved).displayString,
                        shortcutManager.combo(for: .markMaybe).displayString,
                        shortcutManager.combo(for: .markRejected).displayString
                    ]
                )
                workflowRowCard(
                    symbol: "rectangle.3.group.fill",
                    accent: StudioTheme.accentViolet,
                    title: l10n.t("help.workflow.canvas.title"),
                    description: l10n.t("help.workflow.canvas.desc"),
                    badges: [
                        shortcutManager.combo(for: .sendToCanvas).displayString,
                        shortcutManager.combo(for: .canvasFitScene).displayString,
                        shortcutManager.combo(for: .canvasQuickPeek).displayString
                    ]
                )
                workflowRowCard(
                    symbol: "rectangle.split.2x1.fill",
                    accent: StudioTheme.accentCyan,
                    title: l10n.t("help.workflow.compare.title"),
                    description: l10n.t("help.workflow.compare.desc"),
                    badges: [
                        shortcutManager.combo(for: .compareSelected).displayString,
                        shortcutManager.combo(for: .modeCompare).displayString
                    ]
                )
                workflowRowCard(
                    symbol: "doc.zipper",
                    accent: StudioTheme.maybeAmber,
                    title: l10n.t("help.workflow.archive.title"),
                    description: l10n.t("help.workflow.archive.desc"),
                    badges: ["ZIP", "CBZ", ".looop"]
                )
            }
            .padding(18)
        }
    }

    // MARK: - Tab 3: Live Dynamic Shortcuts Cheat Sheet

    private var dynamicShortcutsTab: some View {
        let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(ShortcutCategory.allCases) { category in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(l10n.t(category.localizationKey))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(StudioTheme.accentCyan)
                            .textCase(.uppercase)

                        LazyVGrid(columns: columns, spacing: 6) {
                            ForEach(ShortcutAction.actions(in: category)) { action in
                                HStack(spacing: 8) {
                                    Text(l10n.t(action.localizationKey))
                                        .font(.system(size: 12))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    ShortcutBadgeView(
                                        text: shortcutManager.combo(for: action).displayString,
                                        highlighted: shortcutManager.isCustomized(action)
                                    )
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(StudioTheme.cardBackground(scheme))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
                                )
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            Button {
                dismiss()
                onOpenShortcutSettings()
            } label: {
                Label(l10n.t("settings.tab.shortcuts"), systemImage: "keyboard")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            Spacer()

            Button(l10n.t("common.done")) {
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(StudioTheme.panelBackground(scheme))
    }

    // MARK: - Card Components

    private func guideCard(symbol: String, accent: Color, title: String, description: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(accent.opacity(0.16))
                        .frame(width: 28, height: 28)
                    Image(systemName: symbol)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(accent)
                }
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
            }

            Text(description)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(StudioTheme.cardBackground(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
        )
    }

    private func workflowRowCard(
        symbol: String,
        accent: Color,
        title: String,
        description: String,
        badges: [String]
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(accent.opacity(0.16))
                    .frame(width: 38, height: 38)
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(accent)
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                    Spacer()
                    HStack(spacing: 4) {
                        ForEach(badges, id: \.self) { badge in
                            ShortcutBadgeView(text: badge)
                        }
                    }
                }
                Text(description)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
}
