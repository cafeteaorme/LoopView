import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Native Metal-accelerated Illustration Retouch Studio sheet:
/// 8 hue-preserving tone/clarity sliders, Subtle/Standard/Vivid strength presets,
/// user preset library, interactive Before/After split curtain, draggable & resizable
/// transparent PNG signature overlay, single-image Save As, and one-click Batch Export handoff.
public struct RetouchStudioSheet: View {
    @ObservedObject public var store: AppStore
    @ObservedObject private var retouchStore: RetouchPresetStore
    @ObservedObject private var l10n: L10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var currentItem: MediaItem
    @State private var originalCG: CGImage?
    @State private var originalNS: NSImage?
    @State private var processedNS: NSImage?
    @State private var signatureCG: CGImage?
    @State private var signaturePreviewNS: NSImage?
    @State private var isLoadingImage = true
    @State private var isSaving = false
    @State private var renderTask: Task<Void, Never>?

    // Interactive stage state
    @State private var curtainFraction: CGFloat = 0.5
    @State private var showSplitCurtain: Bool = true
    @State private var isHoldingOriginal: Bool = false
    @State private var lastRenderDurationMs: Double = 0

    // Inline save-preset popover state (zero system alerts)
    @State private var isAddingPreset: Bool = false
    @State private var newPresetName: String = ""

    // Signature interactive drag/resize state
    @State private var sigDragStartNorm: CGPoint?
    @State private var sigResizeStartPercent: Double?

    public init(store: AppStore, item: MediaItem) {
        self.store = store
        self._retouchStore = ObservedObject(wrappedValue: store.retouchStore)
        self._l10n = ObservedObject(wrappedValue: store.l10n)
        self._currentItem = State(initialValue: item)
    }

    private var recipe: RetouchRecipe {
        retouchStore.currentRecipe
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
                    .frame(width: 318)
                    .background(StudioTheme.panelBackground(scheme))

                Divider().overlay(StudioTheme.subtleBorder(scheme))

                rightInteractiveStage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider().overlay(StudioTheme.subtleBorder(scheme))
            footerBar
        }
        .frame(minWidth: 980, idealWidth: 1160, minHeight: 640, idealHeight: 740)
        .background(StudioTheme.windowBackground(scheme))
        .task(id: currentItem.id) {
            await loadPreviewSource(for: currentItem)
        }
        .onAppear {
            refreshSignatureAsset()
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
                .disabled(!canNavigatePrev)
                .opacity(canNavigatePrev ? 1 : 0.35)

                Text(currentItem.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 260, alignment: .leading)

                Button {
                    navigateItem(delta: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canNavigateNext)
                .opacity(canNavigateNext ? 1 : 0.35)
            }

            Spacer()

            // Engine badge (Metal GPU vs CPU + live ms)
            HStack(spacing: 5) {
                Image(systemName: store.retouchEngine.isMetalAvailable ? "cpu" : "gauge.medium")
                    .font(.system(size: 10.5, weight: .semibold))
                Text(store.retouchEngine.isMetalAvailable ? "Metal GPU" : "CPU")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                if lastRenderDurationMs > 0 {
                    Text(String(format: "%.1f ms", lastRenderDurationMs))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(StudioTheme.accentCyan)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Capsule(style: .continuous).fill(StudioTheme.accentCyan.opacity(0.12)))
            .overlay(Capsule(style: .continuous).strokeBorder(StudioTheme.accentCyan.opacity(0.32), lineWidth: 1))

            // Split curtain toggle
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
        .frame(height: 46)
        .background(StudioTheme.panelBackground(scheme))
    }

    // MARK: - Left Controls Sidebar

    private var leftControlsSidebar: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 12) {
                presetsCard
                strengthCard
                slidersCard
                signatureCard
            }
            .padding(12)
        }
    }

    private var presetsCard: some View {
        controlCard(title: l10n.t("retouch.section.presets")) {
            VStack(alignment: .leading, spacing: 8) {
                // Built-in presets 2x2 grid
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
                    }
                }

                // User custom presets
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
                                .help(l10n.t("retouch.preset.delete"))
                            }
                        }
                    }
                }

                // Inline save preset input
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
                }
            }
        }
    }

    private var slidersCard: some View {
        controlCard(title: l10n.t("retouch.section.adjustments")) {
            VStack(spacing: 9) {
                adjustmentSliderRow(
                    label: l10n.t("retouch.slider.brightness"),
                    value: $retouchStore.currentRecipe.adjustments.brightness,
                    range: -100...100,
                    defaultReset: 0
                )
                adjustmentSliderRow(
                    label: l10n.t("retouch.slider.contrast"),
                    value: $retouchStore.currentRecipe.adjustments.contrast,
                    range: -100...100,
                    defaultReset: 0
                )
                adjustmentSliderRow(
                    label: l10n.t("retouch.slider.highlights"),
                    value: $retouchStore.currentRecipe.adjustments.highlights,
                    range: -100...100,
                    defaultReset: 0
                )
                adjustmentSliderRow(
                    label: l10n.t("retouch.slider.shadows"),
                    value: $retouchStore.currentRecipe.adjustments.shadows,
                    range: -100...100,
                    defaultReset: 0
                )
                adjustmentSliderRow(
                    label: l10n.t("retouch.slider.whites"),
                    value: $retouchStore.currentRecipe.adjustments.whites,
                    range: -100...100,
                    defaultReset: 0
                )
                adjustmentSliderRow(
                    label: l10n.t("retouch.slider.blacks"),
                    value: $retouchStore.currentRecipe.adjustments.blacks,
                    range: -100...100,
                    defaultReset: 0
                )
                adjustmentSliderRow(
                    label: l10n.t("retouch.slider.vibrance"),
                    value: $retouchStore.currentRecipe.adjustments.vibrance,
                    range: -100...100,
                    defaultReset: 0
                )
                adjustmentSliderRow(
                    label: l10n.t("retouch.slider.sharpness"),
                    value: $retouchStore.currentRecipe.adjustments.sharpness,
                    range: 0...100,
                    defaultReset: 0
                )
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
                    .help(l10n.t("retouch.slider.doubleClickReset"))
                Spacer()
                Text(formatted)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(rounded == 0 ? Color.secondary : StudioTheme.accentCyan)
                    .frame(width: 40, alignment: .trailing)
            }
            Slider(value: value, in: range, step: 1)
                .controlSize(.small)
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

                    if retouchStore.currentRecipe.signature.imagePath != nil {
                        Button {
                            retouchStore.currentRecipe.signature.imagePath = nil
                            retouchStore.currentRecipe.signature.isEnabled = false
                            signatureCG = nil
                            signaturePreviewNS = nil
                        } label: {
                            Image(systemName: "xmark.circle")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(width: 26, height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(l10n.t("retouch.signature.clear"))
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
                                .background(
                                    RoundedRectangle(cornerRadius: 5)
                                        .fill(Color.black.opacity(0.35))
                                )
                        }
                        Text(sigURL.lastPathComponent)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                if retouchStore.currentRecipe.signature.isEnabled {
                    // Tint mode selector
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
                        }
                    }

                    // Size slider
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
                    }

                    // Opacity slider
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
                    }

                    Text(l10n.t("retouch.signature.dragHint"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Right Interactive Split-Curtain & Signature Stage

    private var rightInteractiveStage: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(scheme == .dark ? 0.88 : 0.84)

                if isLoadingImage || originalNS == nil {
                    ProgressView()
                        .controlSize(.regular)
                } else if let orig = originalNS {
                    let afterImg = processedNS ?? orig
                    let imageFrame = fittedImageRect(
                        imageSize: orig.size,
                        containerSize: CGSize(width: max(geo.size.width - 36, 1), height: max(geo.size.height - 36, 1)),
                        originOffset: CGPoint(x: 18, y: 18)
                    )

                    ZStack(alignment: .topLeading) {
                        // Layer 1: After (Retouched) image
                        Image(nsImage: isHoldingOriginal ? orig : afterImg)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: imageFrame.width, height: imageFrame.height)
                            .position(x: imageFrame.midX, y: imageFrame.midY)

                        // Layer 2: Interactive Draggable & Resizable Signature Overlay (on After side)
                        if !isHoldingOriginal,
                           retouchStore.currentRecipe.signature.isEnabled,
                           let sigPreview = signaturePreviewNS,
                           let sigCG = signatureCG {
                            signatureInteractiveOverlay(
                                sigPreview: sigPreview,
                                sigPixelSize: CGSize(width: sigCG.width, height: sigCG.height),
                                imageFrame: imageFrame
                            )
                        }

                        // Layer 3: Before (Original) masked left of curtain
                        if showSplitCurtain && !isHoldingOriginal {
                            let splitX = imageFrame.minX + imageFrame.width * curtainFraction

                            Image(nsImage: orig)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: imageFrame.width, height: imageFrame.height)
                                .position(x: imageFrame.midX, y: imageFrame.midY)
                                .mask(
                                    HStack(spacing: 0) {
                                        Rectangle()
                                            .frame(width: max(splitX, 0))
                                        Spacer(minLength: 0)
                                    }
                                )
                                .allowsHitTesting(false)

                            // Curtain vertical line + draggable handle
                            ZStack {
                                Rectangle()
                                    .fill(StudioTheme.accentCyan)
                                    .frame(width: 2, height: imageFrame.height)
                                    .shadow(color: .black.opacity(0.65), radius: 3)

                                Circle()
                                    .fill(Color.black.opacity(0.75))
                                    .frame(width: 30, height: 30)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(StudioTheme.accentCyan, lineWidth: 2)
                                    )
                                    .overlay(
                                        Image(systemName: "arrow.left.and.right")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(.white)
                                    )
                                    .shadow(color: .black.opacity(0.5), radius: 4)
                            }
                            .frame(width: 36, height: imageFrame.height)
                            .contentShape(Rectangle())
                            .position(x: splitX, y: imageFrame.midY)
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        let rel = (value.location.x - imageFrame.minX) / max(imageFrame.width, 1)
                                        curtainFraction = min(max(rel, 0.02), 0.98)
                                    }
                            )
                        }
                    }

                    // Before / After floating pills
                    VStack {
                        HStack {
                            if showSplitCurtain || isHoldingOriginal {
                                stagePill(text: l10n.t("retouch.badge.before"), accent: false)
                            }
                            Spacer()
                            if !isHoldingOriginal {
                                stagePill(text: l10n.t("retouch.badge.after"), accent: true)
                            }
                        }
                        .padding(14)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }
            }
        }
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

    private func signatureInteractiveOverlay(
        sigPreview: NSImage,
        sigPixelSize: CGSize,
        imageFrame: CGRect
    ) -> some View {
        let localRect = retouchStore.currentRecipe.signature.resolvedRect(
            for: imageFrame.size,
            signatureSize: sigPixelSize
        )
        let globalRect = CGRect(
            x: imageFrame.minX + localRect.minX,
            y: imageFrame.minY + localRect.minY,
            width: localRect.width,
            height: localRect.height
        )

        return ZStack(alignment: .topLeading) {
            // Draggable signature image + dashed focus frame
            Image(nsImage: sigPreview)
                .resizable()
                .interpolation(.high)
                .opacity(retouchStore.currentRecipe.signature.opacity)
                .frame(width: globalRect.width, height: globalRect.height)
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(
                            StudioTheme.accentCyan.opacity(0.75),
                            style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])
                        )
                )
                .position(x: globalRect.midX, y: globalRect.midY)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if sigDragStartNorm == nil {
                                sigDragStartNorm = CGPoint(
                                    x: retouchStore.currentRecipe.signature.normalizedX,
                                    y: retouchStore.currentRecipe.signature.normalizedY
                                )
                            }
                            guard let start = sigDragStartNorm, imageFrame.width > 1, imageFrame.height > 1 else { return }
                            let nx = start.x + value.translation.width / imageFrame.width
                            let ny = start.y + value.translation.height / imageFrame.height
                            retouchStore.currentRecipe.signature.normalizedX = min(max(Double(nx), 0.02), 0.98)
                            retouchStore.currentRecipe.signature.normalizedY = min(max(Double(ny), 0.02), 0.98)
                        }
                        .onEnded { _ in
                            sigDragStartNorm = nil
                        }
                )

            // Bottom-right resize handle
            Circle()
                .fill(Color.white)
                .frame(width: 13, height: 13)
                .overlay(Circle().strokeBorder(StudioTheme.accentCyan, lineWidth: 2.5))
                .shadow(color: .black.opacity(0.5), radius: 3)
                .position(x: globalRect.maxX, y: globalRect.maxY)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if sigResizeStartPercent == nil {
                                sigResizeStartPercent = retouchStore.currentRecipe.signature.sizePercent
                            }
                            guard let startPct = sigResizeStartPercent, imageFrame.width > 1 else { return }
                            let deltaPct = Double(value.translation.width / imageFrame.width) * 200.0
                            retouchStore.currentRecipe.signature.sizePercent = min(max(startPct + deltaPct, 5.0), 60.0)
                        }
                        .onEnded { _ in
                            sigResizeStartPercent = nil
                        }
                )
        }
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
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Button {
                dismiss()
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
            .disabled(store.filteredItems.isEmpty)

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
            .disabled(originalCG == nil || isSaving)
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
        .background(StudioTheme.panelBackground(scheme))
    }

    // MARK: - Helpers & Actions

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
            signaturePreviewNS = nil
            return
        }
        signatureCG = store.retouchEngine.loadTrimmedSignature(atPath: path)
        refreshSignaturePreviewImage()
    }

    private func refreshSignaturePreviewImage() {
        guard let cg = signatureCG else {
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
        let cg = await store.imageLoader.loadCGImage(for: item.source, maxPixelSize: 1600)
        guard !Task.isCancelled else { return }
        self.originalCG = cg
        if let cg {
            self.originalNS = NSImage(cgImage: cg, size: CGSize(width: cg.width, height: cg.height))
        } else {
            self.originalNS = nil
            self.processedNS = nil
        }
        isLoadingImage = false
        scheduleRender(immediate: true)
    }

    private func scheduleRender(immediate: Bool = false) {
        renderTask?.cancel()
        guard let sourceCG = originalCG else { return }
        let effective = retouchStore.currentRecipe.effectiveAdjustments
        let engine = store.retouchEngine

        if effective.isNeutral {
            processedNS = originalNS
            lastRenderDurationMs = 0
            return
        }

        renderTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 14_000_000)
            }
            guard !Task.isCancelled else { return }

            let result: (NSImage, Double) = await Task.detached(priority: .userInitiated) {
                let t0 = CFAbsoluteTimeGetCurrent()
                let outCG = engine.applyAdjustments(effective, to: sourceCG)
                let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
                let ns = NSImage(cgImage: outCG, size: CGSize(width: outCG.width, height: outCG.height))
                return (ns, elapsedMs)
            }.value

            guard !Task.isCancelled else { return }
            self.processedNS = result.0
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
            store.saveRetouchedCopy(of: currentItem, recipe: retouchStore.currentRecipe, to: destURL)
            isSaving = false
        }
    }

    private func fittedImageRect(imageSize: CGSize, containerSize: CGSize, originOffset: CGPoint) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(origin: originOffset, size: containerSize)
        }
        let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        let x = originOffset.x + (containerSize.width - w) * 0.5
        let y = originOffset.y + (containerSize.height - h) * 0.5
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
