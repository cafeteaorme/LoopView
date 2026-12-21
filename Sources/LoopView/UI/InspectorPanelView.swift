import AppKit
import SwiftUI

/// Collapsible right studio inspector (~284pt) showing RGB Histogram, File & EXIF details, live Color Picker, Review controls, and Quick Edit actions.
public struct InspectorPanelView: View {
    @ObservedObject public var store: AppStore
    @ObservedObject private var inspectorState: InspectorLiveState
    @ObservedObject private var l10n: L10n
    @Environment(\.colorScheme) private var scheme

    public init(store: AppStore) {
        self.store = store
        self._inspectorState = ObservedObject(wrappedValue: store.inspectorState)
        self._l10n = ObservedObject(wrappedValue: store.l10n)
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text(l10n.t("inspector.title"))
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    store.showInspector = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .studioTooltip(l10n.t("tip.inspector.close"))
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(StudioTheme.panelBackground(scheme))

            Divider().overlay(StudioTheme.subtleBorder(scheme))

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 14) {
                    // Color Picker section is useful in all modes even without a browser selection
                    colorPickerSection

                    if let item = store.inspectedMediaItem {
                        histogramSection
                        reviewSection(item: item)
                        quickEditSection(item: item)
                        fileDetailsSection(item: item)
                        exifSection
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 24, weight: .light))
                                .foregroundStyle(.tertiary)
                            Text(
                                store.workspaceMode == .canvas && !store.board.items.isEmpty
                                ? l10n.t("inspector.canvasSelectionHint")
                                : l10n.t("inspector.noSelection")
                            )
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                    }
                }
                .padding(12)
            }
        }
        .background(StudioTheme.panelBackground(scheme))
    }

    // MARK: - RGB Histogram

    private var histogramSection: some View {
        inspectorCard(title: l10n.t("inspector.section.histogram")) {
            RGBHistogramView(histogram: inspectorState.activeHistogram)
                .frame(height: 86)
        }
    }

    // MARK: - Live Color Picker

    private var colorPickerSection: some View {
        inspectorCard(title: l10n.t("inspector.section.colorPicker")) {
            VStack(alignment: .leading, spacing: 8) {
                if let picked = inspectorState.pickedColor {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color(nsColor: picked.nsColor))
                            .frame(width: 40, height: 40)
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                            )

                        VStack(alignment: .leading, spacing: 3) {
                            Text(picked.hexString)
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            Text(picked.rgbString)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 6) {
                        copyButton(title: l10n.t("inspector.colorPicker.copyHex"), value: picked.hexString)
                        copyButton(title: l10n.t("inspector.colorPicker.copyRGB"), value: picked.rgbString)
                    }
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "eyedropper")
                            .font(.system(size: 13))
                            .foregroundStyle(store.isColorPickerActive ? StudioTheme.accentCyan : .secondary)
                        Text(l10n.t("inspector.colorPicker.hint"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func copyButton(title: String, value: String) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            store.showToast("\(l10n.t("common.copied")): \(value)")
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 10))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(StudioTheme.elevatedSurface(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .studioTooltip(l10n.t("tip.inspector.copyColor", value))
    }

    // MARK: - Review Controls

    private func reviewSection(item: MediaItem) -> some View {
        inspectorCard(title: l10n.t("inspector.section.review")) {
            VStack(alignment: .leading, spacing: 10) {
                // Status buttons
                HStack(spacing: 4) {
                    ForEach([ReviewStatus.approved, .maybe, .rejected, .none], id: \.self) { status in
                        let isActive = item.review.status == status
                        Button {
                            store.setReviewStatus(status)
                        } label: {
                            Image(systemName: status.sfSymbolName)
                                .font(.system(size: 13))
                                .foregroundStyle(isActive ? StudioTheme.statusColor(for: status) : .secondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isActive ? StudioTheme.statusColor(for: status).opacity(0.18) : StudioTheme.elevatedSurface(scheme))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(isActive ? StudioTheme.statusColor(for: status).opacity(0.5) : StudioTheme.subtleBorder(scheme), lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .studioTooltip(l10n.t(status.localizationKey))
                    }
                }

                // Star ratings 1..5 (click active star to clear to 0)
                HStack(spacing: 4) {
                    ForEach(1...5, id: \.self) { star in
                        let filled = star <= item.review.rating
                        Button {
                            store.setRating(item.review.rating == star ? 0 : star)
                        } label: {
                            Image(systemName: filled ? "star.fill" : "star")
                                .font(.system(size: 14))
                                .foregroundStyle(filled ? StudioTheme.maybeAmber : Color.secondary.opacity(0.45))
                                .frame(maxWidth: .infinity)
                                .frame(height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .studioTooltip(l10n.t("tip.inspector.starRating", star))
                    }
                }

                // Color tags
                HStack(spacing: 6) {
                    ForEach(ColorTag.allCases) { tag in
                        let isSelected = item.review.colorTag == tag
                        Button {
                            store.setColorTag(tag)
                        } label: {
                            ZStack {
                                if tag == .none {
                                    Image(systemName: "nosign")
                                        .font(.system(size: 12))
                                        .foregroundStyle(isSelected ? .primary : .tertiary)
                                } else {
                                    Circle()
                                        .fill(StudioTheme.swiftUIColor(for: tag))
                                        .frame(width: 15, height: 15)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Color.white, lineWidth: isSelected ? 2 : 0)
                                        )
                                        .scaleEffect(isSelected ? 1.15 : 1.0)
                                }
                            }
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .studioTooltip(l10n.t(tag.localizationKey))
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - Quick Edit Actions

    private func quickEditSection(item: MediaItem) -> some View {
        inspectorCard(title: l10n.t("inspector.section.quickEdit")) {
            VStack(spacing: 6) {
                HStack(spacing: 5) {
                    quickEditIconButton(systemImage: "rotate.left", tooltip: l10n.t("inspector.edit.rotateLeft")) {
                        store.saveTransformedCopy(of: item, rotateDegrees: 270)
                    }
                    quickEditIconButton(systemImage: "rotate.right", tooltip: l10n.t("inspector.edit.rotateRight")) {
                        store.saveTransformedCopy(of: item, rotateDegrees: 90)
                    }
                    quickEditIconButton(systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right", tooltip: l10n.t("inspector.edit.flipH")) {
                        store.saveTransformedCopy(of: item, flipH: true)
                    }
                    quickEditIconButton(systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down", tooltip: l10n.t("inspector.edit.flipV")) {
                        store.saveTransformedCopy(of: item, flipV: true)
                    }
                }

                quickEditRowButton(
                    systemImage: "wand.and.stars",
                    title: l10n.t("inspector.edit.retouchStudio"),
                    tooltip: l10n.t("tip.toolbar.retouch")
                ) {
                    store.openRetouchSheet(for: item)
                }

                quickEditRowButton(
                    systemImage: "crop",
                    title: l10n.t("inspector.edit.cropSaveAs"),
                    tooltip: l10n.t("tip.inspector.cropSaveAs")
                ) {
                    store.openCropSheet(for: item)
                }

                quickEditRowButton(
                    systemImage: "square.and.arrow.up",
                    title: l10n.t("inspector.edit.batchExport"),
                    tooltip: l10n.t("tip.toolbar.export")
                ) {
                    store.showBatchExportSheet = true
                }

                quickEditRowButton(
                    systemImage: "arrow.up.forward.square",
                    title: l10n.t("inspector.edit.revealInFinder"),
                    tooltip: l10n.t("tip.inspector.revealInFinder")
                ) {
                    store.revealInFinder(item)
                }
            }
        }
    }

    private func quickEditIconButton(systemImage: String, tooltip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12.5, weight: .medium))
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(StudioTheme.elevatedSurface(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .studioTooltip(tooltip)
    }

    private func quickEditRowButton(systemImage: String, title: String, tooltip: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(StudioTheme.accentCyan)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                Spacer()
            }
            .padding(.horizontal, 9)
            .frame(height: 27)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(StudioTheme.elevatedSurface(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(StudioTheme.subtleBorder(scheme), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .studioTooltip(tooltip ?? title)
    }

    // MARK: - File & EXIF Details

    private func fileDetailsSection(item: MediaItem) -> some View {
        let meta = inspectorState.activeMetadata
        return inspectorCard(title: l10n.t("inspector.section.file")) {
            VStack(spacing: 6) {
                metaRow(l10n.t("inspector.field.name"), item.name)
                if let meta {
                    metaRow(l10n.t("inspector.field.dimensions"), meta.dimensionsText)
                    if meta.megapixels > 0 {
                        metaRow(l10n.t("inspector.field.megapixels"), String(format: "%.2f MP", meta.megapixels))
                    }
                    metaRow(l10n.t("inspector.field.size"), meta.fileSize > 0 ? meta.formattedFileSize : item.formattedFileSize)
                    if !meta.format.isEmpty {
                        metaRow(l10n.t("inspector.field.format"), meta.format.uppercased())
                    }
                    if let cs = meta.colorSpace, !cs.isEmpty {
                        metaRow(l10n.t("inspector.field.colorSpace"), cs)
                    }
                } else {
                    metaRow(l10n.t("inspector.field.size"), item.formattedFileSize)
                    if !item.fileExtension.isEmpty {
                        metaRow(l10n.t("inspector.field.format"), item.fileExtension.uppercased())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var exifSection: some View {
        if let meta = inspectorState.activeMetadata, hasEXIFData(meta) {
            inspectorCard(title: l10n.t("inspector.section.exif")) {
                VStack(spacing: 6) {
                    if let cam = meta.formattedCamera {
                        metaRow(l10n.t("inspector.field.camera"), cam)
                    }
                    if let lens = meta.lensModel, !lens.isEmpty {
                        metaRow(l10n.t("inspector.field.lens"), lens)
                    }
                    if let iso = meta.iso {
                        metaRow(l10n.t("inspector.field.iso"), "ISO \(iso)")
                    }
                    if let ap = meta.aperture {
                        metaRow(l10n.t("inspector.field.aperture"), String(format: "f/%.1f", ap))
                    }
                    if let shutter = meta.shutterSpeed, !shutter.isEmpty {
                        metaRow(l10n.t("inspector.field.shutter"), shutter)
                    }
                    if let focal = meta.focalLength {
                        metaRow(l10n.t("inspector.field.focalLength"), String(format: "%.0f mm", focal))
                    }
                }
            }
        }
    }

    private func hasEXIFData(_ meta: ImageMetadata) -> Bool {
        meta.formattedCamera != nil ||
        (meta.lensModel != nil && !(meta.lensModel?.isEmpty ?? true)) ||
        meta.iso != nil ||
        meta.aperture != nil ||
        (meta.shutterSpeed != nil && !(meta.shutterSpeed?.isEmpty ?? true)) ||
        meta.focalLength != nil
    }

    // MARK: - Card Helpers

    private func inspectorCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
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

    private func metaRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }
}

// MARK: - Native SwiftUI Canvas RGB Histogram

struct RGBHistogramView: View {
    let histogram: ImageHistogram
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            guard size.width > 4, size.height > 4 else { return }

            // Subtle reference grid lines (25%, 50%, 75%)
            let gridColor = scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.07)
            for fraction in [0.25, 0.5, 0.75] {
                let x = size.width * fraction
                var vLine = Path()
                vLine.move(to: CGPoint(x: x, y: 0))
                vLine.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(vLine, with: .color(gridColor), lineWidth: 1)
            }

            guard !histogram.isEmpty else { return }

            // Compute a gentle 98th-percentile ceiling so extreme single-bin spikes do not crush the curve
            let peak = max(effectivePeak(histogram: histogram), 1.0)

            drawChannel(histogram.red, peak: peak, size: size, fill: Color(red: 1.0, green: 0.28, blue: 0.28, opacity: 0.34), stroke: Color(red: 1.0, green: 0.35, blue: 0.35, opacity: 0.85), in: &context)
            drawChannel(histogram.green, peak: peak, size: size, fill: Color(red: 0.25, green: 0.85, blue: 0.42, opacity: 0.30), stroke: Color(red: 0.3, green: 0.88, blue: 0.45, opacity: 0.82), in: &context)
            drawChannel(histogram.blue, peak: peak, size: size, fill: Color(red: 0.22, green: 0.58, blue: 1.0, opacity: 0.32), stroke: Color(red: 0.32, green: 0.66, blue: 1.0, opacity: 0.85), in: &context)

            // Crisp luminance trace on top
            let lumPath = channelStrokePath(histogram.luminance, peak: peak, size: size)
            context.stroke(
                lumPath,
                with: .color(scheme == .dark ? Color.white.opacity(0.55) : Color.black.opacity(0.45)),
                lineWidth: 1.0
            )
        }
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(scheme == .dark ? Color.black.opacity(0.32) : Color.black.opacity(0.04))
        )
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func effectivePeak(histogram: ImageHistogram) -> Double {
        let allBins = histogram.red + histogram.green + histogram.blue
        let nonZero = allBins.filter { $0 > 0 }.sorted()
        guard !nonZero.isEmpty else { return Double(histogram.maxCount) }
        let idx = min(Int(Double(nonZero.count) * 0.985), nonZero.count - 1)
        return max(Double(nonZero[idx]), Double(histogram.maxCount) * 0.25, 1.0)
    }

    private func drawChannel(
        _ bins: [Int],
        peak: Double,
        size: CGSize,
        fill: Color,
        stroke: Color,
        in context: inout GraphicsContext
    ) {
        guard bins.count >= 2 else { return }
        let stepX = size.width / CGFloat(bins.count - 1)

        var fillPath = Path()
        fillPath.move(to: CGPoint(x: 0, y: size.height))
        for i in bins.indices {
            let norm = min(Double(bins[i]) / peak, 1.0)
            let x = CGFloat(i) * stepX
            let y = size.height - CGFloat(norm) * (size.height - 3)
            fillPath.addLine(to: CGPoint(x: x, y: y))
        }
        fillPath.addLine(to: CGPoint(x: size.width, y: size.height))
        fillPath.closeSubpath()

        context.fill(fillPath, with: .color(fill))
        context.stroke(channelStrokePath(bins, peak: peak, size: size), with: .color(stroke), lineWidth: 0.9)
    }

    private func channelStrokePath(_ bins: [Int], peak: Double, size: CGSize) -> Path {
        guard bins.count >= 2 else { return Path() }
        let stepX = size.width / CGFloat(bins.count - 1)
        var path = Path()
        for i in bins.indices {
            let norm = min(Double(bins[i]) / peak, 1.0)
            let x = CGFloat(i) * stepX
            let y = size.height - CGFloat(norm) * (size.height - 3)
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }
}
