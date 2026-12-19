import AppKit
import SwiftUI

/// Reusable live GitHub Releases update status & installer card (shared by Settings -> Updates and About/Update sheet).
public struct UpdateStatusCardView: View {
    @ObservedObject public var updateService: UpdateService
    @ObservedObject public var l10n: L10n
    @Environment(\.colorScheme) private var scheme

    public init(updateService: UpdateService, l10n: L10n) {
        self.updateService = updateService
        self.l10n = l10n
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                statusIcon
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusHeadline)
                        .font(.system(size: 13, weight: .semibold))
                    Text(l10n.t("settings.updates.currentVersion", updateService.currentVersion))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                primaryActionArea
            }

            stateDetailContent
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

    @ViewBuilder
    private var statusIcon: some View {
        switch updateService.state {
        case .checking, .installing:
            ProgressView()
                .controlSize(.small)
                .frame(width: 26, height: 26)
        case .upToDate:
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 20))
                .foregroundStyle(StudioTheme.approvedGreen)
        case .available, .downloading:
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(StudioTheme.accentCyan)
        case .readyToInstall:
            Image(systemName: "sparkles")
                .font(.system(size: 20))
                .foregroundStyle(StudioTheme.approvedGreen)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 20))
                .foregroundStyle(StudioTheme.rejectedRed)
        case .idle:
            Image(systemName: "arrow.triangle.2.circlepath.circle")
                .font(.system(size: 20))
                .foregroundStyle(StudioTheme.accentCyan)
        }
    }

    private var statusHeadline: String {
        switch updateService.state {
        case .idle:
            return l10n.t("update.title")
        case .checking:
            return l10n.t("update.checking")
        case .upToDate(let current):
            return l10n.t("update.upToDate", current)
        case .available(let release):
            return l10n.t("update.available", release.version)
        case .downloading(let progress, _):
            return l10n.t("update.downloading", Int((progress * 100).rounded()))
        case .readyToInstall:
            return l10n.t("update.readyToInstall")
        case .installing:
            return l10n.t("update.installing")
        case .failed(let message):
            return l10n.t("update.failed", message)
        }
    }

    @ViewBuilder
    private var primaryActionArea: some View {
        switch updateService.state {
        case .idle, .upToDate, .failed:
            Button(l10n.t("update.checkNow")) {
                updateService.checkForUpdates(silent: false)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        case .checking, .installing:
            EmptyView()
        case .available(let release):
            Button(l10n.t("update.download")) {
                updateService.downloadUpdate(release)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        case .downloading:
            Button(l10n.t("update.cancelDownload")) {
                updateService.cancelDownload()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        case .readyToInstall:
            Button(l10n.t("update.installAndRelaunch")) {
                updateService.installAndRelaunch()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private var stateDetailContent: some View {
        switch updateService.state {
        case .available(let release):
            releaseNotesView(release: release)
        case .downloading(let progress, let release):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: progress, total: 1.0)
                if let asset = release.downloadAsset {
                    Text(asset.name)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        case .readyToInstall(_, let release, let sha256Verified):
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label(
                        l10n.t(sha256Verified ? "update.sha256Verified" : "update.sha256Unverified"),
                        systemImage: sha256Verified ? "checkmark.shield.fill" : "shield.slash"
                    )
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(sha256Verified ? StudioTheme.approvedGreen : StudioTheme.maybeAmber)

                    Spacer()

                    Button {
                        updateService.revealDownloadedInFinder()
                    } label: {
                        Label(l10n.t("update.revealInFinder"), systemImage: "arrow.up.forward.square")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                releaseNotesView(release: release)
            }
        case .failed:
            HStack {
                Spacer()
                Button {
                    updateService.openReleasesPage()
                } label: {
                    Label(l10n.t("update.openGitHub"), systemImage: "safari")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func releaseNotesView(release: ReleaseInfo) -> some View {
        if !release.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(l10n.t("update.releaseNotes"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        NSWorkspace.shared.open(release.htmlURL)
                    } label: {
                        Text(l10n.t("update.openGitHub"))
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.link)
                }

                ScrollView(.vertical) {
                    Text(release.body)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 110)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(StudioTheme.panelBackground(scheme))
                )
            }
        }
    }
}

/// Standalone About & GitHub Releases Update Sheet opened from Menu Bar or Toolbar badge.
public struct AboutAndUpdateSheet: View {
    @ObservedObject public var store: AppStore
    @ObservedObject private var updateService: UpdateService
    @ObservedObject private var l10n: L10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    public init(store: AppStore) {
        self.store = store
        self._updateService = ObservedObject(wrappedValue: store.updateService)
        self._l10n = ObservedObject(wrappedValue: store.l10n)
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Hero identity header
            VStack(spacing: 12) {
                appIconBadge

                VStack(spacing: 4) {
                    HStack(spacing: 8) {
                        Text(l10n.t("app.name"))
                            .font(.system(size: 20, weight: .bold))
                        Text("v\(updateService.currentVersion)")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(StudioTheme.accentCyan)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(StudioTheme.accentCyan.opacity(0.16)))
                    }

                    Text(l10n.t("app.tagline"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 10) {
                    Button {
                        NSWorkspace.shared.open(UpdateService.repositoryURL)
                    } label: {
                        Label("github.com/cafeteaorme/LooooooPictures", systemImage: "link")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.link)

                    Text("GPLv3")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(StudioTheme.elevatedSurface(scheme))
                        )
                }
            }
            .padding(.top, 22)
            .padding(.bottom, 16)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .background(StudioTheme.panelBackground(scheme))

            Divider().overlay(StudioTheme.subtleBorder(scheme))

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    UpdateStatusCardView(updateService: updateService, l10n: l10n)

                    HStack {
                        Text(l10n.t("update.repoLabel"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            updateService.openReleasesPage()
                        } label: {
                            Label(l10n.t("update.openGitHub"), systemImage: "arrow.up.forward.square")
                                .font(.system(size: 11.5))
                        }
                        .buttonStyle(.link)
                    }
                    .padding(.horizontal, 4)
                }
                .padding(18)
            }

            Divider().overlay(StudioTheme.subtleBorder(scheme))

            HStack {
                Spacer()
                Button(l10n.t("common.close")) {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(StudioTheme.panelBackground(scheme))
        }
        .frame(width: 520, height: 470)
    }

    @ViewBuilder
    private var appIconBadge: some View {
        if let icon = NSApp.applicationIconImage {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 74, height: 74)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: Color.black.opacity(0.35), radius: 10, x: 0, y: 4)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [StudioTheme.accentCyan.opacity(0.85), StudioTheme.accentViolet.opacity(0.9)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 74, height: 74)
                Image(systemName: "camera.aperture")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.white)
            }
        }
    }
}
