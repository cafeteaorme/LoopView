import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Retouch Studio Tool Mode

private enum RetouchStudioToolMode: String, CaseIterable, Identifiable {
    case tone
    case eraser

    var id: String { rawValue }
}

// MARK: - Retouch Studio Sheet (Metal Tone + Signature + Core ML Magic Eraser)

/// Native Apple Silicon Illustration Retouch Studio sheet:
/// 1. Metal-accelerated 8-slider hue-preserving tone & clarity engine + presets + interactive Before/After curtain
/// 2. Draggable & resizable transparent PNG signature overlay
/// 3. Native Core ML LaMa Magic Eraser (left-drag paint mask, right-drag unpaint mask, crop-and-stitch full-res inpaint)
public struct RetouchStudioSheet: View {
    @ObservedObject public var store: AppStore
    @ObservedObject private var retouchStore: RetouchPresetStore
    @ObservedObject private var eraserModelManager: MagicEraserModelManager
    @ObservedObject private var l10n: L10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var toolMode: RetouchStudioToolMode = .tone
    @State private var currentItem: MediaItem

    // Image state: untouched original vs working (after any Magic Eraser passes) vs tone-adjusted preview
    @State private var baseOriginalPreviewCG: CGImage?
    @State private var baseOriginalPreviewNS: NSImage?
    @State private var workingPreviewCG: CGImage?
    @State private var workingPreviewNS: NSImage?
    @State private var processedPreviewNS: NSImage?

    // Full-resolution working image & undo history stack for lossless Magic Eraser edits
    @State private var workingFullResCG: CGImage?
    @State private var erasedFullResUndoStack: [CGImage] = []
    @State private var hasAppliedEraser: Bool = false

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

    // Signature drag/resize state
    @State private var sigDragStartNorm: CGPoint?
    @State private var sigResizeStartPercent: Double?

    public init(store: AppStore, item: MediaItem) {
        self.store = store
        self._retouchStore = ObservedObject(wrappedValue: store.retouchStore)
        self._eraserModelManager = ObservedObject(wrappedValue: store.magicEraserModelManager)
        self._l10n = ObservedObject(wrappedValue: store.l10n)
        self._currentItem = State(initialValue: item)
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
        .frame(minWidth: 1020, idealWidth: 1200, minHeight: 660, idealHeight: 760)
        .background(StudioTheme.windowBackground(scheme))
        .task(id: currentItem.id) {
            await loadPreviewSource(for: currentItem)
        }
        .onAppear {
            refreshSignatureAsset()
            eraserModelManager.refreshStatus()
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
                .disabled(!canNavigatePrev || isInpainting)
                .opacity((canNavigatePrev && !isInpainting) ? 1 : 0.35)
                .help(l10n.t("tip.retouch.prevImage"))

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
                .help(l10n.t("tip.retouch.nextImage"))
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

            // Split curtain toggle (active in Tone mode)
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
                .help(l10n.t("tip.retouch.splitCompare"))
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
                .help(l10n.t("tip.retouch.holdOriginal"))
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
        .help(l10n.t("tip.retouch.mode.\(mode.rawValue)"))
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
                    .help(l10n.t("tip.retouch.eraser.downloadModel"))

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
                    .help(l10n.t("tip.retouch.eraser.importModel"))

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
                        .help(l10n.t("tip.retouch.eraser.importModel"))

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
                        .help(l10n.t("retouch.eraser.removeModel"))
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
                // Paint green mask vs Unpaint mask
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
                    .help(l10n.t("tip.retouch.eraser.toolPaint"))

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
                    .help(l10n.t("tip.retouch.eraser.toolUnpaint"))
                }

                // Brush size slider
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
                }

                // Stroke Undo / Redo / Clear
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
                    .help(l10n.t("tip.retouch.eraser.undoStroke"))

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
                    .help(l10n.t("tip.retouch.eraser.redoStroke"))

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
                    .help(l10n.t("tip.retouch.eraser.clearMask"))
                }

                // Primary Erase Selection CTA
                let canErase = eraserModelManager.status.isReady && !eraserStrokes.isEmpty && !isInpainting && workingPreviewCG != nil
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
                .help(l10n.t("tip.retouch.eraser.runErase"))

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
                HStack(spacing: 6) {
                    Button {
                        undoLastEraseResult()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.uturn.backward.circle")
                                .font(.system(size: 11.5))
                            Text(l10n.t("retouch.eraser.undoErase"))
                                .font(.system(size: 11.5, weight: .medium))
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
                    .help(l10n.t("tip.retouch.eraser.undoErase"))

                    Button {
                        restoreOriginalImage()
                    } label: {
                        Text(l10n.t("retouch.eraser.restoreOriginal"))
                            .font(.system(size: 11.5, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .frame(height: 27)
                            .background(RoundedRectangle(cornerRadius: 6).fill(StudioTheme.elevatedSurface(scheme)))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!hasAppliedEraser || isInpainting)
                    .opacity((!hasAppliedEraser || isInpainting) ? 0.4 : 1)
                    .help(l10n.t("tip.retouch.eraser.restoreOriginal"))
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
                    .help(l10n.t("tip.retouch.eraser.saveErasedOnly"))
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
                        .help(l10n.t("tip.retouch.applyPreset", title))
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
                    .help(l10n.t("tip.retouch.savePreset"))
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
                        .help(l10n.t("tip.retouch.strength.\(s.rawValue)"))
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
                    .help(l10n.t("tip.retouch.resetNeutral"))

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
                    .help(l10n.t("tip.retouch.resetDefault"))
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
                    .help(l10n.t("tip.retouch.signature.chooseFile"))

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
                            .help(l10n.t("tip.retouch.signature.tint.\(mode.rawValue)"))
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
                    }

                    Text(l10n.t("retouch.signature.dragHint"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Right Interactive Stage

    private var rightInteractiveStage: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(scheme == .dark ? 0.88 : 0.84)

                if isLoadingImage || baseOriginalPreviewNS == nil {
                    ProgressView()
                        .controlSize(.regular)
                } else if let orig = baseOriginalPreviewNS, let workingNS = workingPreviewNS {
                    let afterImg = (toolMode == .eraser ? workingNS : (processedPreviewNS ?? workingNS))
                    let imageFrame = fittedImageRect(
                        imageSize: orig.size,
                        containerSize: CGSize(width: max(geo.size.width - 36, 1), height: max(geo.size.height - 36, 1)),
                        originOffset: CGPoint(x: 18, y: 18)
                    )

                    ZStack(alignment: .topLeading) {
                        // Base display layer
                        Image(nsImage: isHoldingOriginal ? orig : afterImg)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: imageFrame.width, height: imageFrame.height)
                            .position(x: imageFrame.midX, y: imageFrame.midY)

                        if toolMode == .tone {
                            // Draggable Signature Overlay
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

                            // Split Curtain Before/After Comparison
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
                        } else if !isHoldingOriginal {
                            // Native AppKit Magic Eraser Brush Overlay (left-drag paint, right-drag unpaint, live cursor ring)
                            MagicEraserBrushOverlay(
                                strokes: $eraserStrokes,
                                brushDiameterPoints: CGFloat(brushSizePx),
                                isRemoveMode: isBrushRemoveMode,
                                isDisabled: isInpainting,
                                onStrokeCommitted: {
                                    eraserRedoStack.removeAll()
                                    eraserErrorMessage = nil
                                }
                            )
                            .frame(width: imageFrame.width, height: imageFrame.height)
                            .position(x: imageFrame.midX, y: imageFrame.midY)
                        }
                    }

                    // Top floating stage status badges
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
                        Spacer()
                    }
                    .allowsHitTesting(false)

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
            .help(l10n.t("tip.retouch.done"))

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
            .disabled(store.filteredItems.isEmpty || isInpainting)
            .help(l10n.t("tip.retouch.batchExport"))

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
            .help(l10n.t("tip.retouch.saveCopy"))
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
        guard let compiledURL = eraserModelManager.activeCompiledModelURL else {
            eraserErrorMessage = MagicEraserError.modelNotInstalled.localizedDescription
            return
        }
        guard !eraserStrokes.isEmpty else { return }

        isInpainting = true
        eraserErrorMessage = nil
        let strokesSnapshot = eraserStrokes
        let itemSource = currentItem.source
        let existingFullRes = workingFullResCG
        let engine = store.magicEraserEngine
        let loader = store.imageLoader
        let editService = store.editService

        Task {
            do {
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
                    let preview = editService.resizeIfNeeded(image: result.image, maxEdgePixels: 1600)
                    return (result.image, result.durationMs, preview)
                }.value

                guard !Task.isCancelled else { return }
                // Push previous state onto undo stack (capped at 6 full-res frames for memory safety)
                erasedFullResUndoStack.append(sourceFullRes)
                if erasedFullResUndoStack.count > 6 {
                    erasedFullResUndoStack.removeFirst()
                }
                workingFullResCG = erasedFull
                workingPreviewCG = previewCG
                workingPreviewNS = NSImage(cgImage: previewCG, size: CGSize(width: previewCG.width, height: previewCG.height))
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
        workingFullResCG = previousFull
        let preview = store.editService.resizeIfNeeded(image: previousFull, maxEdgePixels: 1600)
        workingPreviewCG = preview
        workingPreviewNS = NSImage(cgImage: preview, size: CGSize(width: preview.width, height: preview.height))
        hasAppliedEraser = !erasedFullResUndoStack.isEmpty
        eraserStrokes.removeAll()
        eraserRedoStack.removeAll()
        scheduleRender(immediate: true)
    }

    private func restoreOriginalImage() {
        erasedFullResUndoStack.removeAll()
        workingFullResCG = nil
        workingPreviewCG = baseOriginalPreviewCG
        workingPreviewNS = baseOriginalPreviewNS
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
        workingFullResCG = nil
        erasedFullResUndoStack.removeAll()
        hasAppliedEraser = false
        eraserStrokes.removeAll()
        eraserRedoStack.removeAll()
        eraserErrorMessage = nil

        let cg = await store.imageLoader.loadCGImage(for: item.source, maxPixelSize: 1600)
        guard !Task.isCancelled else { return }
        self.baseOriginalPreviewCG = cg
        self.workingPreviewCG = cg
        if let cg {
            let ns = NSImage(cgImage: cg, size: CGSize(width: cg.width, height: cg.height))
            self.baseOriginalPreviewNS = ns
            self.workingPreviewNS = ns
        } else {
            self.baseOriginalPreviewNS = nil
            self.workingPreviewNS = nil
            self.processedPreviewNS = nil
        }
        isLoadingImage = false
        scheduleRender(immediate: true)
    }

    private func scheduleRender(immediate: Bool = false) {
        renderTask?.cancel()
        guard let sourceCG = workingPreviewCG else { return }
        let effective = retouchStore.currentRecipe.effectiveAdjustments
        let engine = store.retouchEngine

        if effective.isNeutral {
            processedPreviewNS = workingPreviewNS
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
            self.processedPreviewNS = result.0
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
            if let erasedFull = workingFullResCG, hasAppliedEraser {
                store.saveRetouchedCGImage(erasedFull, sourceItem: currentItem, recipe: retouchStore.currentRecipe, to: destURL)
            } else {
                store.saveRetouchedCopy(of: currentItem, recipe: retouchStore.currentRecipe, to: destURL)
            }
            isSaving = false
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
            store.saveRetouchedCGImage(erasedFull, sourceItem: currentItem, recipe: nil, to: destURL)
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

// MARK: - Native AppKit Magic Eraser Brush Overlay (Left-Drag Paint / Right-Drag Unpaint / Live Cursor Ring)

private struct MagicEraserBrushOverlay: NSViewRepresentable {
    @Binding var strokes: [EraserStroke]
    var brushDiameterPoints: CGFloat
    var isRemoveMode: Bool
    var isDisabled: Bool
    var onStrokeCommitted: () -> Void

    func makeNSView(context: Context) -> MagicEraserCanvasNSView {
        let view = MagicEraserCanvasNSView()
        view.onCommitStroke = { stroke in
            DispatchQueue.main.async {
                self.strokes.append(stroke)
                self.onStrokeCommitted()
            }
        }
        return view
    }

    func updateNSView(_ nsView: MagicEraserCanvasNSView, context: Context) {
        nsView.strokes = strokes
        nsView.brushDiameterPoints = brushDiameterPoints
        nsView.isRemoveMode = isRemoveMode
        nsView.isDisabled = isDisabled
        nsView.needsDisplay = true
    }
}

private final class MagicEraserCanvasNSView: NSView {
    var strokes: [EraserStroke] = []
    var brushDiameterPoints: CGFloat = 36
    var isRemoveMode: Bool = false
    var isDisabled: Bool = false
    var onCommitStroke: ((EraserStroke) -> Void)?

    private var activeStroke: EraserStroke?
    private var hoverPoint: CGPoint?
    private var trackingAreaRef: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        hoverPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        hoverPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hoverPoint = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        beginStroke(with: event, forceRemove: isRemoveMode)
    }

    override func mouseDragged(with event: NSEvent) {
        continueStroke(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        finishStroke()
    }

    override func rightMouseDown(with event: NSEvent) {
        // Right-click drag always erases green painted mask strokes (zero mode-switch friction)
        beginStroke(with: event, forceRemove: true)
    }

    override func rightMouseDragged(with event: NSEvent) {
        continueStroke(with: event)
    }

    override func rightMouseUp(with event: NSEvent) {
        finishStroke()
    }

    private func beginStroke(with event: NSEvent, forceRemove: Bool) {
        guard !isDisabled, bounds.width > 1, bounds.height > 1 else { return }
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt
        let norm = normalizedPoint(from: pt)
        let ratio = brushDiameterPoints / max(bounds.width, 1)
        activeStroke = EraserStroke(points: [norm], brushWidthRatio: ratio, isRemoveMask: forceRemove)
        needsDisplay = true
    }

    private func continueStroke(with event: NSEvent) {
        guard !isDisabled, activeStroke != nil, bounds.width > 1, bounds.height > 1 else { return }
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt
        let norm = normalizedPoint(from: pt)
        if let last = activeStroke?.points.last {
            let dx = (norm.x - last.x) * bounds.width
            let dy = (norm.y - last.y) * bounds.height
            if hypot(dx, dy) >= 1.5 {
                activeStroke?.points.append(norm)
            }
        } else {
            activeStroke?.points.append(norm)
        }
        needsDisplay = true
    }

    private func finishStroke() {
        guard let stroke = activeStroke else { return }
        activeStroke = nil
        if !stroke.points.isEmpty {
            strokes.append(stroke)
            onCommitStroke?(stroke)
        }
        needsDisplay = true
    }

    private func normalizedPoint(from pt: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(pt.x / max(bounds.width, 1), 0), 1),
            y: min(max(pt.y / max(bounds.height, 1), 0), 1)
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 1, bounds.height > 1 else { return }

        // Render uniform semi-transparent green mask layer using transparency group so overlapping strokes stay evenly translucent
        let allStrokes = activeStroke.map { strokes + [$0] } ?? strokes
        if !allStrokes.isEmpty {
            ctx.saveGState()
            ctx.setAlpha(0.52)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            for stroke in allStrokes where !stroke.points.isEmpty {
                let lw = max(stroke.brushWidthRatio * bounds.width, 2.0)
                ctx.setLineWidth(lw)
                if stroke.isRemoveMask {
                    ctx.setBlendMode(.clear)
                    ctx.setStrokeColor(NSColor.clear.cgColor)
                    ctx.setFillColor(NSColor.clear.cgColor)
                } else {
                    ctx.setBlendMode(.normal)
                    let green = NSColor(calibratedRed: 0.14, green: 0.88, blue: 0.54, alpha: 1.0).cgColor
                    ctx.setStrokeColor(green)
                    ctx.setFillColor(green)
                }

                if stroke.points.count == 1 {
                    let p = CGPoint(x: stroke.points[0].x * bounds.width, y: stroke.points[0].y * bounds.height)
                    ctx.fillEllipse(in: CGRect(x: p.x - lw * 0.5, y: p.y - lw * 0.5, width: lw, height: lw))
                } else {
                    ctx.beginPath()
                    let first = stroke.points[0]
                    ctx.move(to: CGPoint(x: first.x * bounds.width, y: first.y * bounds.height))
                    for pt in stroke.points.dropFirst() {
                        ctx.addLine(to: CGPoint(x: pt.x * bounds.width, y: pt.y * bounds.height))
                    }
                    ctx.strokePath()
                }
            }
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }

        // Crisp live brush cursor ring
        if let hover = hoverPoint, !isDisabled {
            let r = max(brushDiameterPoints * 0.5, 3)
            let rect = CGRect(x: hover.x - r, y: hover.y - r, width: r * 2, height: r * 2)
            ctx.saveGState()
            ctx.setLineWidth(2.2)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.65).cgColor)
            ctx.strokeEllipse(in: rect)
            ctx.setLineWidth(1.2)
            let ringColor = isRemoveMode
                ? NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 0.95)
                : NSColor(calibratedRed: 0.20, green: 0.92, blue: 0.58, alpha: 0.95)
            ctx.setStrokeColor(ringColor.cgColor)
            ctx.strokeEllipse(in: rect)
            ctx.restoreGState()
        }
    }
}
