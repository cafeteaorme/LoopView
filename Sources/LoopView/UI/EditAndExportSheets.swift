import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Crop & Save As Sheet

enum CropAspectPreset: String, CaseIterable, Identifiable {
    case free
    case square
    case fourThree
    case sixteenNine

    var id: String { rawValue }

    var localizationKey: String {
        "crop.aspect.\(rawValue)"
    }

    var ratio: CGFloat? {
        switch self {
        case .free: return nil
        case .square: return 1.0
        case .fourThree: return 4.0 / 3.0
        case .sixteenNine: return 16.0 / 9.0
        }
    }
}

/// Interactive non-destructive Crop & Save As sheet (never overwrites original file).
public struct CropAndSaveSheet: View {
    @ObservedObject public var store: AppStore
    public let item: MediaItem
    @ObservedObject private var l10n: L10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var previewImage: NSImage?
    @State private var pixelSize: CGSize = .zero
    @State private var aspectPreset: CropAspectPreset = .free
    /// Normalized crop rect in `[0...1]` top-left coordinates.
    @State private var cropRect: CGRect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
    @State private var dragStartRect: CGRect?
    @State private var isSaving = false

    public init(store: AppStore, item: MediaItem) {
        self.store = store
        self.item = item
        self._l10n = ObservedObject(wrappedValue: store.l10n)
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text(l10n.t("crop.title"))
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                if pixelSize.width > 0, pixelSize.height > 0 {
                    let outW = Int((cropRect.width * pixelSize.width).rounded())
                    let outH = Int((cropRect.height * pixelSize.height).rounded())
                    Text("\(outW) × \(outH)")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(StudioTheme.accentCyan)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(StudioTheme.panelBackground(scheme))

            Divider().overlay(StudioTheme.subtleBorder(scheme))

            // Interactive crop stage
            GeometryReader { geo in
                ZStack {
                    Color.black.opacity(0.9)

                    if let nsImage = previewImage {
                        let imageFrame = fittedImageRect(imageSize: nsImage.size, containerSize: geo.size.insetBy(dx: 24, dy: 24), originOffset: CGPoint(x: 24, y: 24))

                        Image(nsImage: nsImage)
                            .resizable()
                            .frame(width: imageFrame.width, height: imageFrame.height)
                            .position(x: imageFrame.midX, y: imageFrame.midY)

                        cropOverlay(in: imageFrame)
                    } else {
                        ProgressView()
                            .controlSize(.regular)
                    }
                }
            }
            .frame(minWidth: 640, minHeight: 420)

            Divider().overlay(StudioTheme.subtleBorder(scheme))

            // Footer controls
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    ForEach(CropAspectPreset.allCases) { preset in
                        let selected = aspectPreset == preset
                        Button {
                            aspectPreset = preset
                            applyAspectPreset(preset)
                        } label: {
                            Text(l10n.t(preset.localizationKey))
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? .white : .secondary)
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(selected ? StudioTheme.accentCyan.opacity(0.85) : StudioTheme.cardBackground(scheme))
                                )
                        }
                        .buttonStyle(.plain)
                        .studioTooltip(l10n.t("tip.crop.aspect"))
                    }
                }

                Button(l10n.t("crop.reset")) {
                    aspectPreset = .free
                    cropRect = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .studioTooltip(l10n.t("tip.crop.reset"))

                Spacer()

                Text(l10n.t("crop.note"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Button(l10n.t("common.cancel")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(l10n.t("crop.saveAs")) {
                    promptSaveCropped()
                }
                .buttonStyle(.borderedProminent)
                .disabled(previewImage == nil || isSaving)
                .studioTooltip(l10n.t("tip.crop.saveAs"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(StudioTheme.panelBackground(scheme))
        }
        .frame(width: 780, height: 560)
        .task(id: item.id) {
            if let cg = await store.imageLoader.loadCGImage(for: item.source, maxPixelSize: 2048) {
                self.pixelSize = CGSize(width: cg.width, height: cg.height)
                self.previewImage = NSImage(cgImage: cg, size: CGSize(width: cg.width, height: cg.height))
            }
            if let meta = await store.imageLoader.extractMetadata(for: item.source), meta.pixelWidth > 0, meta.pixelHeight > 0 {
                self.pixelSize = CGSize(width: meta.pixelWidth, height: meta.pixelHeight)
            }
        }
    }

    // MARK: - Crop Overlay & Handles

    private func cropOverlay(in imageFrame: CGRect) -> some View {
        let selFrame = CGRect(
            x: imageFrame.minX + cropRect.minX * imageFrame.width,
            y: imageFrame.minY + cropRect.minY * imageFrame.height,
            width: cropRect.width * imageFrame.width,
            height: cropRect.height * imageFrame.height
        )

        return ZStack(alignment: .topLeading) {
            // Dimmed outer mask using even-odd fill
            Path { path in
                path.addRect(imageFrame)
                path.addRect(selFrame)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)

            // Draggable interior area + rule-of-thirds grid
            Rectangle()
                .fill(Color.white.opacity(0.001))
                .frame(width: max(selFrame.width, 1), height: max(selFrame.height, 1))
                .overlay(
                    ZStack {
                        // Rule of thirds lines
                        Path { p in
                            let w = selFrame.width
                            let h = selFrame.height
                            p.move(to: CGPoint(x: w / 3, y: 0)); p.addLine(to: CGPoint(x: w / 3, y: h))
                            p.move(to: CGPoint(x: 2 * w / 3, y: 0)); p.addLine(to: CGPoint(x: 2 * w / 3, y: h))
                            p.move(to: CGPoint(x: 0, y: h / 3)); p.addLine(to: CGPoint(x: w, y: h / 3))
                            p.move(to: CGPoint(x: 0, y: 2 * h / 3)); p.addLine(to: CGPoint(x: w, y: 2 * h / 3))
                        }
                        .stroke(Color.white.opacity(0.32), lineWidth: 0.75)

                        Rectangle()
                            .strokeBorder(StudioTheme.accentCyan, lineWidth: 2)
                    }
                )
                .position(x: selFrame.midX, y: selFrame.midY)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if dragStartRect == nil { dragStartRect = cropRect }
                            guard let start = dragStartRect, imageFrame.width > 1, imageFrame.height > 1 else { return }
                            let dx = value.translation.width / imageFrame.width
                            let dy = value.translation.height / imageFrame.height
                            let newX = min(max(start.origin.x + dx, 0), 1.0 - start.width)
                            let newY = min(max(start.origin.y + dy, 0), 1.0 - start.height)
                            cropRect = CGRect(x: newX, y: newY, width: start.width, height: start.height)
                        }
                        .onEnded { _ in
                            dragStartRect = nil
                        }
                )

            // 4 Corner Handles
            cornerHandle(at: CGPoint(x: selFrame.minX, y: selFrame.minY), corner: .topLeft, imageFrame: imageFrame)
            cornerHandle(at: CGPoint(x: selFrame.maxX, y: selFrame.minY), corner: .topRight, imageFrame: imageFrame)
            cornerHandle(at: CGPoint(x: selFrame.minX, y: selFrame.maxY), corner: .bottomLeft, imageFrame: imageFrame)
            cornerHandle(at: CGPoint(x: selFrame.maxX, y: selFrame.maxY), corner: .bottomRight, imageFrame: imageFrame)
        }
    }

    private enum CropCorner { case topLeft, topRight, bottomLeft, bottomRight }

    private func cornerHandle(at point: CGPoint, corner: CropCorner, imageFrame: CGRect) -> some View {
        Circle()
            .fill(Color.white)
            .frame(width: 14, height: 14)
            .overlay(Circle().strokeBorder(StudioTheme.accentCyan, lineWidth: 2.5))
            .shadow(color: .black.opacity(0.45), radius: 3)
            .position(point)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStartRect == nil { dragStartRect = cropRect }
                        guard let start = dragStartRect, imageFrame.width > 1, imageFrame.height > 1 else { return }
                        let dx = value.translation.width / imageFrame.width
                        let dy = value.translation.height / imageFrame.height
                        let minDim: CGFloat = 0.05

                        var minX = start.minX
                        var minY = start.minY
                        var maxX = start.maxX
                        var maxY = start.maxY

                        switch corner {
                        case .topLeft:
                            minX = min(max(start.minX + dx, 0), maxX - minDim)
                            minY = min(max(start.minY + dy, 0), maxY - minDim)
                        case .topRight:
                            maxX = max(min(start.maxX + dx, 1), minX + minDim)
                            minY = min(max(start.minY + dy, 0), maxY - minDim)
                        case .bottomLeft:
                            minX = min(max(start.minX + dx, 0), maxX - minDim)
                            maxY = max(min(start.maxY + dy, 1), minY + minDim)
                        case .bottomRight:
                            maxX = max(min(start.maxX + dx, 1), minX + minDim)
                            maxY = max(min(start.maxY + dy, 1), minY + minDim)
                        }

                        if let targetRatio = aspectPreset.ratio, imageFrame.width > 1, imageFrame.height > 1 {
                            let imgAspect = (pixelSize.width > 0 && pixelSize.height > 0)
                                ? (pixelSize.width / pixelSize.height)
                                : (imageFrame.width / imageFrame.height)
                            let normRatio = max(targetRatio / max(imgAspect, 0.05), 0.05)

                            let isLeft = (corner == .topLeft || corner == .bottomLeft)
                            let isTop = (corner == .topLeft || corner == .topRight)
                            let anchorX = isLeft ? start.maxX : start.minX
                            let anchorY = isTop ? start.maxY : start.minY

                            let maxAvailW = isLeft ? anchorX : (1.0 - anchorX)
                            let maxAvailH = isTop ? anchorY : (1.0 - anchorY)

                            // Raw dragged extents from the opposite anchor corner
                            let rawW = max(isLeft ? (anchorX - (start.minX + dx)) : ((start.maxX + dx) - anchorX), minDim)
                            let rawH = max(isTop ? (anchorY - (start.minY + dy)) : ((start.maxY + dy) - anchorY), minDim)

                            // Pick the axis with larger proportional drag so both horizontal & vertical drags respond smoothly
                            var lockedW: CGFloat
                            var lockedH: CGFloat
                            if abs(dx) >= abs(dy) {
                                lockedW = rawW
                                lockedH = lockedW / normRatio
                            } else {
                                lockedH = rawH
                                lockedW = lockedH * normRatio
                            }

                            // Clamp proportionally to available bounds while strictly preserving normRatio
                            if lockedW > maxAvailW {
                                lockedW = maxAvailW
                                lockedH = lockedW / normRatio
                            }
                            if lockedH > maxAvailH {
                                lockedH = maxAvailH
                                lockedW = lockedH * normRatio
                            }

                            // Enforce minimum size proportionally
                            if lockedW < minDim {
                                lockedW = min(minDim, maxAvailW)
                                lockedH = lockedW / normRatio
                            }
                            if lockedH < minDim {
                                lockedH = min(minDim, maxAvailH)
                                lockedW = lockedH * normRatio
                            }

                            let originX = isLeft ? (anchorX - lockedW) : anchorX
                            let originY = isTop ? (anchorY - lockedH) : anchorY
                            cropRect = CGRect(
                                x: min(max(originX, 0), 1.0 - lockedW),
                                y: min(max(originY, 0), 1.0 - lockedH),
                                width: lockedW,
                                height: lockedH
                            )
                        } else {
                            cropRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                        }
                    }
                    .onEnded { _ in
                        dragStartRect = nil
                    }
            )
    }

    private func applyAspectPreset(_ preset: CropAspectPreset) {
        guard let targetRatio = preset.ratio, pixelSize.width > 0, pixelSize.height > 0 else { return }
        let imgAspect = pixelSize.width / pixelSize.height
        let normRatio = targetRatio / imgAspect
        let centerX = cropRect.midX
        let centerY = cropRect.midY

        var w = cropRect.width
        var h = w / max(normRatio, 0.05)
        if h > 1.0 {
            h = 0.9
            w = h * normRatio
        }
        if w > 1.0 {
            w = 0.9
            h = w / normRatio
        }
        let x = min(max(centerX - w * 0.5, 0), 1.0 - w)
        let y = min(max(centerY - h * 0.5, 0), 1.0 - h)
        cropRect = CGRect(x: x, y: y, width: w, height: h)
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

    private func promptSaveCropped() {
        let suggested = store.editService.suggestedEditedCopyURL(for: item, suffix: "_cropped")
        let panel = NSSavePanel()
        panel.directoryURL = suggested.deletingLastPathComponent()
        panel.nameFieldStringValue = suggested.lastPathComponent
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        panel.prompt = l10n.t("crop.saveAs")

        if panel.runModal() == .OK, let destURL = panel.url {
            isSaving = true
            store.saveTransformedCopy(of: item, cropRect: cropRect, to: destURL)
            isSaving = false
            dismiss()
        }
    }
}

private extension CGSize {
    func insetBy(dx: CGFloat, dy: CGFloat) -> CGSize {
        CGSize(width: max(width - dx * 2, 1), height: max(height - dy * 2, 1))
    }
}

// MARK: - Batch Export Sheet

enum BatchExportScope: String, CaseIterable, Identifiable {
    case selected
    case approved
    case allFiltered

    var id: String { rawValue }
}

/// Batch Export sheet: format (JPEG/PNG/HEIC/TIFF), quality slider, max edge resize, output directory picker, and live progress bar.
public struct BatchExportSheet: View {
    @ObservedObject public var store: AppStore
    @ObservedObject private var l10n: L10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var scope: BatchExportScope = .selected
    @State private var format: ImageExportFormat = .jpeg
    @State private var quality: Double = 0.90
    @State private var maxEdgePreset: Int = 0 // 0 = original
    @State private var applyRetouchRecipe: Bool
    @State private var destinationURL: URL
    @State private var isExporting = false
    @State private var completedCount = 0
    @State private var totalCount = 0
    @State private var exportDoneMessage: String?
    @State private var exportTask: Task<Void, Never>?

    private let resizePresets: [Int] = [0, 1280, 1920, 2560, 3840]

    public init(store: AppStore) {
        self.store = store
        self._l10n = ObservedObject(wrappedValue: store.l10n)
        let defaultDir: URL
        if let container = store.currentContainerURL {
            defaultDir = store.isArchiveContainer ? container.deletingLastPathComponent() : container.appendingPathComponent("Exported")
        } else {
            defaultDir = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory())
        }
        self._destinationURL = State(initialValue: defaultDir)
        let shouldApplyRetouch = store.batchExportApplyRetouchByDefault && !store.retouchStore.currentRecipe.isIdentity
        self._applyRetouchRecipe = State(initialValue: shouldApplyRetouch)
    }

    private var selectedItemsList: [MediaItem] { store.selectedItems }
    private var approvedItemsList: [MediaItem] { store.allItems.filter { $0.review.status == .approved } }
    private var allFilteredList: [MediaItem] { store.filteredItems }

    private var activeTargetItems: [MediaItem] {
        switch scope {
        case .selected: return selectedItemsList
        case .approved: return approvedItemsList
        case .allFiltered: return allFilteredList
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(l10n.t("export.title"))
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .background(StudioTheme.panelBackground(scheme))

            Divider().overlay(StudioTheme.subtleBorder(scheme))

            Form {
                Section(l10n.t("export.scope")) {
                    Picker("", selection: $scope) {
                        Text(l10n.t("export.scope.selected", selectedItemsList.count)).tag(BatchExportScope.selected)
                        Text(l10n.t("export.scope.approved", approvedItemsList.count)).tag(BatchExportScope.approved)
                        Text(l10n.t("export.scope.allFiltered", allFilteredList.count)).tag(BatchExportScope.allFiltered)
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                }

                Section(l10n.t("export.format")) {
                    Picker(l10n.t("export.format"), selection: $format) {
                        ForEach(ImageExportFormat.allCases) { fmt in
                            Text(fmt.displayName).tag(fmt)
                        }
                    }
                    .pickerStyle(.segmented)

                    if format == .jpeg || format == .heic {
                        HStack {
                            Text(l10n.t("export.quality"))
                            Slider(value: $quality, in: 0.3...1.0, step: 0.05)
                                .focusable(false)
                            Text("\(Int((quality * 100).rounded()))%")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 40, alignment: .trailing)
                        }
                    }

                    Picker(l10n.t("export.resize"), selection: $maxEdgePreset) {
                        ForEach(resizePresets, id: \.self) { edge in
                            if edge == 0 {
                                Text(l10n.t("export.resize.original")).tag(0)
                            } else {
                                Text("\(edge) px").tag(edge)
                            }
                        }
                    }
                }

                Section(l10n.t("export.retouch.section")) {
                    Toggle(isOn: $applyRetouchRecipe) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.t("export.retouch.toggle"))
                                .font(.system(size: 12.5, weight: .medium))
                            Text(retouchSummaryText)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(store.retouchStore.currentRecipe.isIdentity)
                }

                Section(l10n.t("export.destination")) {
                    HStack {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(StudioTheme.accentCyan)
                        Text(destinationURL.path)
                            .font(.system(size: 11.5, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button(l10n.t("export.chooseFolder")) {
                            chooseDestinationFolder()
                        }
                        .studioTooltip(l10n.t("tip.export.chooseFolder"))
                    }
                }
            }
            .formStyle(.grouped)
            .frame(minHeight: 280)

            if isExporting || exportDoneMessage != nil {
                VStack(alignment: .leading, spacing: 6) {
                    if isExporting {
                        ProgressView(value: Double(completedCount), total: max(Double(totalCount), 1))
                        Text(l10n.t("export.progress", completedCount, totalCount))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    } else if let done = exportDoneMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(StudioTheme.approvedGreen)
                            Text(done)
                                .font(.system(size: 12, weight: .medium))
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
            }

            Divider().overlay(StudioTheme.subtleBorder(scheme))

            HStack {
                Spacer()
                Button(exportDoneMessage != nil ? l10n.t("common.close") : l10n.t("common.cancel")) {
                    exportTask?.cancel()
                    exportTask = nil
                    isExporting = false
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(l10n.t("export.start")) {
                    runBatchExport()
                }
                .buttonStyle(.borderedProminent)
                .disabled(activeTargetItems.isEmpty || isExporting)
                .studioTooltip(l10n.t("tip.export.start"))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(StudioTheme.panelBackground(scheme))
        }
        .frame(width: 520, height: 545)
        .onDisappear {
            store.batchExportApplyRetouchByDefault = false
            exportTask?.cancel()
            exportTask = nil
        }
    }

    private var retouchSummaryText: String {
        let recipe = store.retouchStore.currentRecipe
        if recipe.isIdentity {
            return l10n.t("export.retouch.emptyHint")
        }
        var parts: [String] = []
        if !recipe.adjustments.isNeutral {
            parts.append(l10n.t(recipe.strength.localizationKey))
        }
        if recipe.signature.hasActiveOverlay {
            parts.append(l10n.t("retouch.section.signature"))
        }
        return parts.joined(separator: " · ")
    }

    private func chooseDestinationFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = destinationURL
        panel.prompt = l10n.t("export.chooseFolder")
        if panel.runModal() == .OK, let url = panel.url {
            destinationURL = url
        }
    }

    private func runBatchExport() {
        let items = activeTargetItems
        guard !items.isEmpty else { return }

        isExporting = true
        exportDoneMessage = nil
        completedCount = 0
        totalCount = items.count

        let options = BatchExportOptions(
            format: format,
            quality: quality,
            maxEdgePixels: maxEdgePreset > 0 ? maxEdgePreset : nil,
            outputDirectory: destinationURL,
            retouchRecipe: applyRetouchRecipe ? store.retouchStore.currentRecipe : nil
        )

        exportTask?.cancel()
        exportTask = Task {
            do {
                let exported = try await store.editService.batchExport(items: items, options: options) { done, total in
                    Task { @MainActor in
                        guard !Task.isCancelled else { return }
                        self.completedCount = done
                        self.totalCount = total
                    }
                }
                guard !Task.isCancelled else { return }
                isExporting = false
                let msg = l10n.t("export.done", exported.count)
                exportDoneMessage = msg
                store.showToast(msg)
            } catch {
                guard !Task.isCancelled else { return }
                isExporting = false
                store.showToast(l10n.t("toast.errorGeneric", error.localizedDescription))
            }
            exportTask = nil
        }
    }
}

// MARK: - Inline Finder-Grade Rename Sheet (v2.0.0)

public struct RenameItemSheet: View {
    @ObservedObject public var store: AppStore
    public let item: MediaItem
    @ObservedObject private var l10n: L10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var draftBaseName: String
    @State private var errorMessage: String?

    public init(store: AppStore, item: MediaItem) {
        self.store = store
        self.item = item
        self._l10n = ObservedObject(wrappedValue: store.l10n)
        self._draftBaseName = State(initialValue: (item.name as NSString).deletingPathExtension)
    }

    private var fileExtensionSuffix: String {
        let ext = (item.name as NSString).pathExtension
        return ext.isEmpty ? "" : ".\(ext)"
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "pencil.line")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(StudioTheme.accentCyan)
                Text(l10n.t("rename.title"))
                    .font(.system(size: 14.5, weight: .semibold))
                Spacer()
            }

            HStack(spacing: 6) {
                TextField(l10n.t("rename.placeholder"), text: $draftBaseName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
                    .onSubmit { commitRename() }

                if !fileExtensionSuffix.isEmpty {
                    Text(fileExtensionSuffix)
                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(StudioTheme.rejectedRed)
            }

            HStack {
                Spacer()
                Button(l10n.t("common.cancel")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(l10n.t("rename.confirm")) {
                    commitRename()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(draftBaseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 420)
        .background(StudioTheme.windowBackground(scheme))
    }

    private func commitRename() {
        errorMessage = nil
        let candidate = draftBaseName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return }
        do {
            _ = try store.renameItem(item, toNewFilename: candidate)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
