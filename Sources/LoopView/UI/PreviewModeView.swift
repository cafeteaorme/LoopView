import AppKit
import SwiftUI

/// Full-viewport Instant Lightbox Preview Mode with auto-hiding translucent glass HUD,
/// on-demand bottom mini filmstrip, floating EXIF/histogram info card, and 950ms review flash badge.
public struct PreviewModeView: View {
    @ObservedObject public var store: AppStore
    @ObservedObject private var l10n: L10n
    @Environment(\.colorScheme) private var scheme

    @State private var isHUDVisible: Bool = true
    @State private var isHoveringHUD: Bool = false
    @State private var hudHideTask: Task<Void, Never>?

    public init(store: AppStore) {
        self.store = store
        self._l10n = ObservedObject(wrappedValue: store.l10n)
    }

    private var shouldShowHUD: Bool {
        isHUDVisible || isHoveringHUD || store.showPreviewFilmstrip || store.showPreviewInfoHUD
    }

    private var currentIndexDisplay: (current: Int, total: Int)? {
        let total = store.filteredItems.count
        guard total > 0 else { return nil }
        if let activeID = store.activeItemID,
           let idx = store.filteredItems.firstIndex(where: { $0.id == activeID }) {
            return (idx + 1, total)
        }
        return (1, total)
    }

    public var body: some View {
        ZStack {
            // Full-bleed studio backdrop
            StudioTheme.windowBackground(scheme)
                .ignoresSafeArea()

            // Edge-to-edge native AppKit image viewport (2pt fit inset, full trackpad gestures)
            SingleImageViewRepresentable(
                store: store,
                item: store.activeItem,
                isActive: true,
                isPreviewLightbox: true,
                onPointerActivity: {
                    wakeHUD()
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Dedicated leaf Review Flash Badge (observes hudState directly, zero MainWindowView rebuild)
            PreviewReviewFlashOverlay(
                hudState: store.hudState,
                l10n: l10n,
                animationsEnabled: store.animationsEnabled
            )
            .allowsHitTesting(false)
            .zIndex(25)

            // Vision AI Processing Indicator (Subject Cutout / OCR)
            if store.isVisionProcessing {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(l10n.t("vision.processing"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule(style: .continuous)
                        .fill(StudioTheme.panelBackground(scheme).opacity(0.92))
                        .shadow(color: Color.black.opacity(0.38), radius: 12, x: 0, y: 5)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(StudioTheme.accentCyan.opacity(0.45), lineWidth: 1)
                )
                .zIndex(28)
            }

            // Top-Right Floating Glass EXIF & Histogram Info Card (never shifts centered image!)
            if store.showPreviewInfoHUD {
                VStack {
                    HStack {
                        Spacer()
                        PreviewFloatingInfoCard(
                            store: store,
                            inspectorState: store.inspectorState
                        )
                        .padding(.top, 64)
                        .padding(.trailing, 16)
                        .onHover { hovering in
                            updateHUDHover(hovering)
                        }
                    }
                    Spacer()
                }
                .transition(
                    store.animationsEnabled
                    ? .move(edge: .trailing).combined(with: .opacity)
                    : .identity
                )
                .zIndex(30)
            }

            // Auto-hiding Top & Bottom Floating Glass HUD
            VStack(spacing: 0) {
                if shouldShowHUD {
                    topFloatingPill
                        .padding(.top, 14)
                        .padding(.horizontal, 16)
                        .onHover { hovering in
                            updateHUDHover(hovering)
                        }
                        .transition(store.animationsEnabled ? .move(edge: .top).combined(with: .opacity) : .identity)
                }

                Spacer()

                if shouldShowHUD {
                    VStack(spacing: 8) {
                        // Animated GIF/APNG/WebP playback controls (only visible on multi-frame animated images)
                        PreviewAnimationControlBar(store: store, hudState: store.hudState, l10n: l10n)
                            .onHover { hovering in
                                updateHUDHover(hovering)
                            }

                        // Active Slideshow Floating Control Bar
                        if store.isSlideshowRunning {
                            slideshowControlPill
                                .onHover { hovering in
                                    updateHUDHover(hovering)
                                }
                                .transition(store.animationsEnabled ? .move(edge: .bottom).combined(with: .opacity) : .identity)
                        }

                        if store.showPreviewFilmstrip && !store.filteredItems.isEmpty {
                            bottomMiniFilmstrip
                                .padding(.horizontal, 18)
                                .onHover { hovering in
                                    updateHUDHover(hovering)
                                }
                                .transition(store.animationsEnabled ? .move(edge: .bottom).combined(with: .opacity) : .identity)
                        }

                        bottomFloatingPill
                            .onHover { hovering in
                                updateHUDHover(hovering)
                            }

                        Text(
                            l10n.t(
                                store.previewOrigin == .finderLaunch
                                ? "preview.hint.escClose"
                                : "preview.hint.escBack"
                            )
                        )
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(StudioTheme.panelBackground(scheme).opacity(0.72))
                        )
                        .allowsHitTesting(false)
                    }
                    .padding(.bottom, 14)
                    .transition(store.animationsEnabled ? .move(edge: .bottom).combined(with: .opacity) : .identity)
                }
            }
            .animation(store.animationsEnabled ? .easeOut(duration: 0.18) : nil, value: shouldShowHUD)
            .animation(store.animationsEnabled ? .spring(response: 0.25, dampingFraction: 0.84) : nil, value: store.showPreviewFilmstrip)
            .animation(store.animationsEnabled ? .spring(response: 0.25, dampingFraction: 0.84) : nil, value: store.showPreviewInfoHUD)
            .zIndex(20)
        }
        .onAppear {
            wakeHUD()
        }
        .onDisappear {
            hudHideTask?.cancel()
            hudHideTask = nil
        }
    }

    // MARK: - Top Floating Glass Pill

    private var topFloatingPill: some View {
        HStack(spacing: 10) {
            // File readout + counter
            HStack(spacing: 8) {
                if let item = store.activeItem {
                    Text(item.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 240, alignment: .leading)

                    if let size = item.pixelSize, size.width > 0, size.height > 0 {
                        Text("\(Int(size.width)) × \(Int(size.height))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    if item.fileSize > 0 {
                        Text(item.formattedFileSize)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }

                if let count = currentIndexDisplay {
                    Text(l10n.t("preview.counter", count.current, count.total))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(StudioTheme.accentCyan)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(StudioTheme.accentCyan.opacity(0.16)))
                }
            }

            Spacer(minLength: 8)

            // Live Zoom % badge (decoupled leaf view)
            PreviewZoomBadge(hudState: store.hudState, store: store)

            Divider().frame(height: 16).opacity(0.35)

            // Open Studio Workspace pill button
            Button {
                store.expandPreviewToWorkspace()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 11, weight: .semibold))
                    Text(l10n.t("preview.openWorkspace"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [StudioTheme.accentCyan.opacity(0.92), StudioTheme.accentViolet.opacity(0.92)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(StudioPressButtonStyle(animationsEnabled: store.animationsEnabled))
            .studioTooltip(l10n.t("tip.preview.openWorkspace"))

            // Quick Tools: Info, Always on Top, Grayscale, Eyedropper, Exit
            HStack(spacing: 3) {
                StudioIconButton(
                    systemImage: "info.circle",
                    label: l10n.t("preview.toggleInfo"),
                    tooltip: l10n.t("tip.preview.toggleInfo"),
                    isActive: store.showPreviewInfoHUD
                ) {
                    store.showPreviewInfoHUD.toggle()
                }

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

                Divider().frame(height: 16).opacity(0.35).padding(.horizontal, 2)

                StudioIconButton(
                    systemImage: "xmark",
                    label: l10n.t("preview.exit"),
                    tooltip: l10n.t("tip.preview.exit")
                ) {
                    store.exitPreviewMode()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(
            Capsule(style: .continuous)
                .fill(StudioTheme.panelBackground(scheme).opacity(0.88))
                .shadow(color: Color.black.opacity(0.38), radius: 14, x: 0, y: 6)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(StudioTheme.strongBorder(scheme), lineWidth: 1)
        )
    }

    // MARK: - Bottom Floating Glass Pill (No Slideshow)

    private var bottomFloatingPill: some View {
        let currentStatus = store.activeItem?.review.status ?? .none
        let canNavigate = store.filteredItems.count > 1

        return HStack(spacing: 4) {
            // Prev / Next
            StudioIconButton(
                systemImage: "chevron.left",
                label: l10n.t("preview.prevImage"),
                tooltip: l10n.t("tip.preview.prevImage"),
                isDisabled: !canNavigate
            ) {
                store.selectPreviousItem()
            }

            StudioIconButton(
                systemImage: "chevron.right",
                label: l10n.t("preview.nextImage"),
                tooltip: l10n.t("tip.preview.nextImage"),
                isDisabled: !canNavigate
            ) {
                store.selectNextItem()
            }

            pillDivider

            // Fit & 100% Actual Pixels
            StudioIconButton(
                systemImage: "arrow.down.right.and.arrow.up.left",
                label: l10n.t("preview.zoomFit"),
                tooltip: l10n.t("tip.preview.zoomFit")
            ) {
                store.previewResetFitTrigger += 1
            }

            StudioIconButton(
                systemImage: "1.magnifyingglass",
                label: l10n.t("preview.zoomActual"),
                tooltip: l10n.t("tip.preview.zoomActual")
            ) {
                store.previewToggle100Trigger += 1
            }

            // Rotate CCW / CW + Mirror Flip H + Loupe Magnifier + Slideshow
            StudioIconButton(
                systemImage: "rotate.left",
                label: l10n.t("preview.rotateLeft"),
                tooltip: l10n.t("tip.preview.rotateLeft")
            ) {
                store.previewRotateCCWTrigger += 1
            }

            StudioIconButton(
                systemImage: "rotate.right",
                label: l10n.t("preview.rotateRight"),
                tooltip: l10n.t("tip.preview.rotateRight")
            ) {
                store.previewRotateCWTrigger += 1
            }

            StudioIconButton(
                systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                label: l10n.t("preview.flipHorizontal"),
                tooltip: l10n.t("tip.preview.flipHorizontal"),
                isActive: store.previewFlipHorizontal
            ) {
                store.togglePreviewFlipHorizontal()
            }

            StudioIconButton(
                systemImage: "magnifyingglass.circle",
                label: l10n.t("preview.loupe"),
                tooltip: l10n.t("tip.preview.loupe"),
                isActive: store.previewLoupeActive
            ) {
                store.togglePreviewLoupe()
            }

            StudioIconButton(
                systemImage: store.isSlideshowRunning ? "stop.circle.fill" : "play.rectangle",
                label: store.isSlideshowRunning ? l10n.t("slideshow.stop") : l10n.t("slideshow.start"),
                tooltip: l10n.t("tip.preview.slideshow"),
                isActive: store.isSlideshowRunning,
                isDisabled: store.filteredItems.count < 2
            ) {
                store.toggleSlideshow()
            }

            pillDivider

            // Review Approve / Maybe / Reject
            reviewStatusButton(
                status: .approved,
                symbol: "checkmark.circle.fill",
                isSelected: currentStatus == .approved,
                tint: StudioTheme.approvedGreen,
                label: l10n.t("tip.review.approve")
            )
            reviewStatusButton(
                status: .maybe,
                symbol: "questionmark.circle.fill",
                isSelected: currentStatus == .maybe,
                tint: StudioTheme.maybeAmber,
                label: l10n.t("tip.review.maybe")
            )
            reviewStatusButton(
                status: .rejected,
                symbol: "xmark.circle.fill",
                isSelected: currentStatus == .rejected,
                tint: StudioTheme.rejectedRed,
                label: l10n.t("tip.review.reject")
            )

            pillDivider

            // Retouch Studio, Send to Canvas, Move to Trash, Mini Filmstrip
            StudioIconButton(
                systemImage: "wand.and.stars",
                label: l10n.t("toolbar.retouch"),
                tooltip: l10n.t("tip.toolbar.retouch"),
                isDisabled: store.activeItem == nil
            ) {
                store.openRetouchSheet(for: store.activeItem)
            }

            StudioIconButton(
                systemImage: "rectangle.stack.badge.plus",
                label: l10n.t("preview.sendToCanvas"),
                tooltip: l10n.t("tip.preview.sendToCanvas"),
                isDisabled: store.activeItem == nil
            ) {
                store.sendSelectedToCanvas()
            }

            StudioIconButton(
                systemImage: "trash",
                label: l10n.t("browser.context.moveToTrash"),
                tooltip: l10n.t("tip.preview.moveToTrash"),
                isDestructive: true,
                isDisabled: store.activeItem == nil || store.isArchiveContainer
            ) {
                store.recycleSelectedToTrash()
            }

            pillDivider

            StudioIconButton(
                systemImage: "film",
                label: l10n.t("preview.toggleFilmstrip"),
                tooltip: l10n.t("tip.preview.toggleFilmstrip"),
                isActive: store.showPreviewFilmstrip,
                isDisabled: store.filteredItems.isEmpty
            ) {
                store.showPreviewFilmstrip.toggle()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(StudioTheme.panelBackground(scheme).opacity(0.90))
                .shadow(color: Color.black.opacity(0.42), radius: 16, x: 0, y: 8)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(StudioTheme.strongBorder(scheme), lineWidth: 1)
        )
    }

    private func reviewStatusButton(
        status: ReviewStatus,
        symbol: String,
        isSelected: Bool,
        tint: Color,
        label: String
    ) -> some View {
        Button {
            store.setReviewStatus(isSelected ? .none : status)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(isSelected ? tint : .secondary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? tint.opacity(0.18) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(isSelected ? tint.opacity(0.5) : Color.clear, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(StudioPressButtonStyle(animationsEnabled: store.animationsEnabled))
        .disabled(store.activeItem == nil)
        .studioTooltip(label)
    }

    private var slideshowControlPill: some View {
        let intervals: [Double] = [2.0, 3.0, 5.0, 8.0]
        return HStack(spacing: 6) {
            Image(systemName: "play.circle.fill")
                .font(.system(size: 12.5))
                .foregroundStyle(StudioTheme.accentCyan)

            Text(l10n.t("slideshow.playing"))
                .font(.system(size: 11.5, weight: .semibold))

            pillDivider

            ForEach(intervals, id: \.self) { sec in
                let selected = abs(store.slideshowIntervalSeconds - sec) < 0.1
                Button {
                    store.setSlideshowInterval(sec)
                } label: {
                    Text("\(Int(sec))s")
                        .font(.system(size: 11, weight: selected ? .bold : .medium, design: .monospaced))
                        .foregroundStyle(selected ? .white : .secondary)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(
                            Capsule(style: .continuous)
                                .fill(selected ? StudioTheme.accentCyan.opacity(0.85) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
            }

            pillDivider

            StudioIconButton(
                systemImage: "shuffle",
                label: l10n.t("slideshow.shuffle"),
                tooltip: l10n.t("tip.slideshow.shuffle"),
                isActive: store.slideshowShuffle
            ) {
                store.toggleSlideshowShuffle()
            }

            StudioIconButton(
                systemImage: "xmark",
                label: l10n.t("slideshow.stop"),
                tooltip: l10n.t("slideshow.stop")
            ) {
                store.stopSlideshow()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(StudioTheme.panelBackground(scheme).opacity(0.92))
                .shadow(color: Color.black.opacity(0.38), radius: 12, x: 0, y: 5)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(StudioTheme.accentCyan.opacity(0.45), lineWidth: 1)
        )
    }

    private var pillDivider: some View {
        Divider()
            .frame(height: 16)
            .opacity(0.38)
            .padding(.horizontal, 2)
    }

    // MARK: - On-Demand Bottom Mini Filmstrip

    private var bottomMiniFilmstrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(store.filteredItems) { item in
                        let isActive = store.activeItemID == item.id
                        Button {
                            store.selectItem(item, mode: .replace)
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                AsyncThumbnailImage(
                                    source: item.source,
                                    maxPixelSize: 256,
                                    imageLoader: store.imageLoader,
                                    contentMode: .fill,
                                    animationsEnabled: store.animationsEnabled
                                )
                                .frame(width: 72, height: 54)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                                if item.review.status != .none || item.review.colorTag != .none {
                                    HStack(spacing: 2) {
                                        if item.review.colorTag != .none {
                                            Circle()
                                                .fill(StudioTheme.swiftUIColor(for: item.review.colorTag))
                                                .frame(width: 6, height: 6)
                                        }
                                        if item.review.status != .none {
                                            Circle()
                                                .fill(StudioTheme.statusColor(for: item.review.status))
                                                .frame(width: 6, height: 6)
                                        }
                                    }
                                    .padding(4)
                                }
                            }
                            .frame(width: 72, height: 54)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(
                                        isActive ? StudioTheme.accentCyan : StudioTheme.subtleBorder(scheme),
                                        lineWidth: isActive ? 2 : 1
                                    )
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(item.id)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .frame(maxWidth: 720, maxHeight: 70)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(StudioTheme.panelBackground(scheme).opacity(0.88))
                    .shadow(color: Color.black.opacity(0.36), radius: 12, x: 0, y: 6)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(StudioTheme.strongBorder(scheme), lineWidth: 1)
            )
            .onAppear {
                if let activeID = store.activeItemID {
                    proxy.scrollTo(activeID, anchor: .center)
                }
            }
            .onChange(of: store.activeItemID) { _, newID in
                if let id = newID {
                    if store.animationsEnabled {
                        withAnimation(.easeOut(duration: 0.16)) {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    } else {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }
        }
    }

    // MARK: - 2.0s Auto-Hiding HUD Activity Timer

    private func wakeHUD() {
        if !isHUDVisible {
            isHUDVisible = true
        }
        scheduleHUDAutoHide()
    }

    private func updateHUDHover(_ hovering: Bool) {
        isHoveringHUD = hovering
        if hovering {
            hudHideTask?.cancel()
            isHUDVisible = true
        } else {
            scheduleHUDAutoHide()
        }
    }

    private func scheduleHUDAutoHide() {
        hudHideTask?.cancel()
        hudHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            if !isHoveringHUD && !store.showPreviewFilmstrip && !store.showPreviewInfoHUD {
                isHUDVisible = false
            }
        }
    }
}

// MARK: - Decoupled Leaf Subviews (Zero Full-Window Rebuilds)

private struct PreviewZoomBadge: View {
    @ObservedObject var hudState: LiveHUDState
    let store: AppStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            store.previewToggle100Trigger += 1
        } label: {
            Text("\(hudState.previewZoomPercent)%")
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 24)
                .padding(.horizontal, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(StudioTheme.cardBackground(scheme))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct PreviewReviewFlashOverlay: View {
    @ObservedObject var hudState: LiveHUDState
    @ObservedObject var l10n: L10n
    let animationsEnabled: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack {
            if let flash = hudState.previewReviewFlash {
                let accent = Color(hex: flash.accentHex) ?? StudioTheme.accentCyan
                HStack(spacing: 8) {
                    if let stars = flash.starCount {
                        HStack(spacing: 3) {
                            ForEach(1...5, id: \.self) { idx in
                                Image(systemName: idx <= stars ? "star.fill" : "star")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(idx <= stars ? StudioTheme.maybeAmber : Color.secondary.opacity(0.4))
                            }
                        }
                    } else {
                        Image(systemName: flash.symbolName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(accent)
                        Text(l10n.t(flash.labelKey))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    Capsule(style: .continuous)
                        .fill(StudioTheme.panelBackground(scheme).opacity(0.92))
                        .shadow(color: Color.black.opacity(0.4), radius: 14, x: 0, y: 6)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(accent.opacity(0.55), lineWidth: 1.2)
                )
                .padding(.top, 68)
                .transition(
                    animationsEnabled
                    ? .scale(scale: 0.90).combined(with: .opacity)
                    : .identity
                )
            }
            Spacer()
        }
        .animation(animationsEnabled ? .spring(response: 0.24, dampingFraction: 0.78) : nil, value: hudState.previewReviewFlash?.id)
    }
}

private struct PreviewFloatingInfoCard: View {
    @ObservedObject var store: AppStore
    @ObservedObject var inspectorState: InspectorLiveState
    @ObservedObject private var l10n: L10n
    @Environment(\.colorScheme) private var scheme

    init(store: AppStore, inspectorState: InspectorLiveState) {
        self.store = store
        self.inspectorState = inspectorState
        self._l10n = ObservedObject(wrappedValue: store.l10n)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(l10n.t("inspector.title"))
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    store.showPreviewInfoHUD = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            RGBHistogramView(histogram: inspectorState.activeHistogram)
                .frame(height: 74)

            if let item = store.activeItem {
                let meta = inspectorState.activeMetadata
                VStack(spacing: 5) {
                    infoRow(l10n.t("inspector.field.dimensions"), meta?.dimensionsText ?? fallbackDimensions(item))
                    infoRow(l10n.t("inspector.field.size"), (meta?.fileSize ?? 0) > 0 ? (meta?.formattedFileSize ?? item.formattedFileSize) : item.formattedFileSize)
                    if let fmt = meta?.format, !fmt.isEmpty {
                        infoRow(l10n.t("inspector.field.format"), fmt.uppercased())
                    } else if !item.fileExtension.isEmpty {
                        infoRow(l10n.t("inspector.field.format"), item.fileExtension.uppercased())
                    }
                    if let cs = meta?.colorSpace, !cs.isEmpty {
                        infoRow(l10n.t("inspector.field.colorSpace"), cs)
                    }
                    if let cam = meta?.formattedCamera {
                        infoRow(l10n.t("inspector.field.camera"), cam)
                    }
                    if let lens = meta?.lensModel, !lens.isEmpty {
                        infoRow(l10n.t("inspector.field.lens"), lens)
                    }
                    if let iso = meta?.iso {
                        infoRow(l10n.t("inspector.field.iso"), "ISO \(iso)")
                    }
                    if let ap = meta?.aperture {
                        infoRow(l10n.t("inspector.field.aperture"), String(format: "f/%.1f", ap))
                    }
                    if let shutter = meta?.shutterSpeed, !shutter.isEmpty {
                        infoRow(l10n.t("inspector.field.shutter"), shutter)
                    }
                    if let focal = meta?.focalLength {
                        infoRow(l10n.t("inspector.field.focalLength"), String(format: "%.0f mm", focal))
                    }
                }
            }

            if let picked = inspectorState.pickedColor {
                Divider().overlay(StudioTheme.subtleBorder(scheme))
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color(nsColor: picked.nsColor))
                        .frame(width: 26, height: 26)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                        )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(picked.hexString)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        Text(picked.rgbString)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(picked.hexString, forType: .string)
                        store.showToast("\(l10n.t("common.copied")): \(picked.hexString)")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                            .frame(width: 24, height: 24)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(StudioTheme.elevatedSurface(scheme))
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .studioTooltip(l10n.t("inspector.colorPicker.copyHex"))
                }
            }
        }
        .padding(12)
        .frame(width: 268)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(StudioTheme.panelBackground(scheme).opacity(0.90))
                .shadow(color: Color.black.opacity(0.42), radius: 16, x: 0, y: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(StudioTheme.strongBorder(scheme), lineWidth: 1)
        )
    }

    private func fallbackDimensions(_ item: MediaItem) -> String {
        if let size = item.pixelSize, size.width > 0, size.height > 0 {
            return "\(Int(size.width)) × \(Int(size.height))"
        }
        return "-"
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

private extension Color {
    init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let intVal = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((intVal >> 16) & 0xFF) / 255.0
        let g = Double((intVal >> 8) & 0xFF) / 255.0
        let b = Double(intVal & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

// MARK: - Decoupled Animated Image Playback Pill (GIF / APNG / Animated WebP)

struct PreviewAnimationControlBar: View {
    @ObservedObject var store: AppStore
    @ObservedObject var hudState: LiveHUDState
    @ObservedObject var l10n: L10n
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if hudState.animationFrameCount > 1 {
            let maxIdx = max(hudState.animationFrameCount - 1, 1)
            let speeds: [Double] = [0.5, 1.0, 2.0]

            HStack(spacing: 6) {
                StudioIconButton(
                    systemImage: hudState.animationIsPlaying ? "pause.fill" : "play.fill",
                    label: l10n.t("animation.playPause"),
                    tooltip: l10n.t("animation.playPause")
                ) {
                    store.animationTogglePlayTrigger += 1
                }

                StudioIconButton(
                    systemImage: "backward.frame.fill",
                    label: l10n.t("animation.prevFrame"),
                    tooltip: l10n.t("animation.prevFrame")
                ) {
                    store.animationStepTrigger = (store.animationStepTrigger.id + 1, -1)
                }

                Slider(
                    value: Binding(
                        get: { Double(min(max(hudState.animationFrameIndex, 0), maxIdx)) },
                        set: { val in
                            store.animationSeekTrigger = (store.animationSeekTrigger.id + 1, Int(val.rounded()))
                        }
                    ),
                    in: 0...Double(maxIdx),
                    step: 1
                )
                .controlSize(.small)
                .frame(width: 120)
                .focusable(false)

                StudioIconButton(
                    systemImage: "forward.frame.fill",
                    label: l10n.t("animation.nextFrame"),
                    tooltip: l10n.t("animation.nextFrame")
                ) {
                    store.animationStepTrigger = (store.animationStepTrigger.id + 1, 1)
                }

                Text("\(hudState.animationFrameIndex + 1)/\(hudState.animationFrameCount)")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44)

                Divider().frame(height: 14).opacity(0.35)

                HStack(spacing: 2) {
                    ForEach(speeds, id: \.self) { spd in
                        let selected = abs(store.animationSpeedMultiplier - spd) < 0.05
                        Button {
                            store.animationSpeedMultiplier = spd
                        } label: {
                            Text(spd == 1.0 ? "1x" : (spd == 0.5 ? "0.5x" : "2x"))
                                .font(.system(size: 10, weight: selected ? .bold : .medium, design: .monospaced))
                                .foregroundStyle(selected ? .white : .secondary)
                                .padding(.horizontal, 5)
                                .frame(height: 20)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(selected ? StudioTheme.accentCyan.opacity(0.85) : Color.clear)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                    }
                }
                .studioTooltip(l10n.t("animation.speed"))

                StudioIconButton(
                    systemImage: "camera.aperture",
                    label: l10n.t("animation.exportFrame"),
                    tooltip: l10n.t("animation.exportFrame")
                ) {
                    store.animationExportFrameTrigger += 1
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(StudioTheme.panelBackground(scheme).opacity(0.92))
                    .shadow(color: Color.black.opacity(0.40), radius: 12, x: 0, y: 5)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(StudioTheme.strongBorder(scheme), lineWidth: 1)
            )
        }
    }
}
