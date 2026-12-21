import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Refined macOS Dark-Studio-first visual tokens with adaptive Light mode support.
public enum StudioTheme {
    public static let accentCyan = Color(red: 0.22, green: 0.74, blue: 0.97)
    public static let accentViolet = Color(red: 0.56, green: 0.45, blue: 0.98)
    public static let approvedGreen = Color(red: 0.19, green: 0.82, blue: 0.35)
    public static let maybeAmber = Color(red: 1.0, green: 0.72, blue: 0.12)
    public static let rejectedRed = Color(red: 1.0, green: 0.27, blue: 0.23)

    public static func windowBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.09, green: 0.095, blue: 0.11) : Color(nsColor: .windowBackgroundColor)
    }

    public static func panelBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.12, green: 0.125, blue: 0.145) : Color(nsColor: .controlBackgroundColor)
    }

    public static func cardBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.155, green: 0.162, blue: 0.188) : Color(nsColor: .underPageBackgroundColor)
    }

    public static func elevatedSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.18, green: 0.19, blue: 0.22) : Color(nsColor: .controlColor)
    }

    public static func subtleBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.09)
    }

    public static func strongBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.16)
    }

    public static func statusColor(for status: ReviewStatus) -> Color {
        switch status {
        case .none: return .secondary
        case .approved: return approvedGreen
        case .maybe: return maybeAmber
        case .rejected: return rejectedRed
        }
    }

    public static func swiftUIColor(for tag: ColorTag) -> Color {
        if let ns = tag.nsColor {
            return Color(nsColor: ns)
        }
        return .secondary
    }

    /// Quantizes requested thumbnail pixel size into discrete cache buckets (256 / 384 / 512 / 768)
    /// so resizing windows or dragging the thumbnail size slider never thrashes disk/memory caches.
    public static func quantizedThumbnailSize(for rawPixels: Int) -> Int {
        if rawPixels <= 256 { return 256 }
        if rawPixels <= 384 { return 384 }
        if rawPixels <= 512 { return 512 }
        return 768
    }
}

/// Subtle Apple-grade press scale button style (0.96 spring on press when animations are enabled).
/// Keeps `.contentShape(Rectangle())` on the OUTER unscaled bounds so the clickable hit box never shrinks.
struct StudioPressButtonStyle: ButtonStyle {
    let animationsEnabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && animationsEnabled ? 0.96 : 1.0)
            .animation(
                animationsEnabled ? .spring(response: 0.20, dampingFraction: 0.72) : nil,
                value: configuration.isPressed
            )
            .contentShape(Rectangle())
    }
}

/// Compact studio icon toggle / action button for toolbars and floating pills.
struct StudioIconButton: View {
    let systemImage: String
    let label: String
    var tooltip: String? = nil
    var isActive: Bool = false
    var isDestructive: Bool = false
    var isDisabled: Bool = false
    var showTitle: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var isHovering = false

    private var animationsEnabled: Bool {
        SettingsStore.shared.settings.enableUIAnimations && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 12.5, weight: .medium))
                if showTitle {
                    Text(label)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, showTitle ? 9 : 7)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioPressButtonStyle(animationsEnabled: animationsEnabled))
        .focusable(false)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.42 : 1.0)
        .studioTooltip(tooltip ?? label)
        .onHover { hovering in
            isHovering = hovering
        }
    }

    private var foregroundColor: Color {
        if isDestructive {
            return isHovering ? .white : StudioTheme.rejectedRed
        }
        if isActive {
            return StudioTheme.accentCyan
        }
        return .primary
    }

    private var backgroundColor: Color {
        if isDestructive && isHovering {
            return StudioTheme.rejectedRed.opacity(0.85)
        }
        if isActive {
            return StudioTheme.accentCyan.opacity(scheme == .dark ? 0.18 : 0.14)
        }
        if isHovering {
            return scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)
        }
        return Color.clear
    }

    private var borderColor: Color {
        if isActive {
            return StudioTheme.accentCyan.opacity(0.45)
        }
        if isHovering {
            return StudioTheme.subtleBorder(scheme)
        }
        return Color.clear
    }
}

/// Non-blocking animated dark-studio diagonal shimmer placeholder for loading thumbnails.
struct StudioShimmerPlaceholder: View {
    let animationsEnabled: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var phase: CGFloat = -1.0

    var body: some View {
        ZStack {
            (scheme == .dark ? Color.white.opacity(0.045) : Color.black.opacity(0.045))

            if animationsEnabled {
                GeometryReader { geo in
                    let w = max(geo.size.width, 40)
                    LinearGradient(
                        colors: [
                            Color.clear,
                            (scheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.45)),
                            Color.clear
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(width: w * 0.85)
                    .offset(x: phase * w * 1.4)
                }
                .clipped()
                .onAppear {
                    phase = -1.0
                    withAnimation(.linear(duration: 1.25).repeatForever(autoreverses: false)) {
                        phase = 1.4
                    }
                }
            }

            Image(systemName: "photo")
                .font(.system(size: 16, weight: .light))
                .foregroundStyle(.tertiary)
        }
    }
}

/// Zero-overlap async thumbnail loader backed by `ImageLoaderService`.
/// Always wraps the image inside `Color.clear.overlay(...).clipped()` so no aspect ratio can ever expand past its frame.
struct AsyncThumbnailImage: View {
    let source: MediaSource
    let maxPixelSize: Int
    let imageLoader: ImageLoaderService
    var contentMode: ContentMode = .fit
    var animationsEnabled: Bool = true

    @State private var image: NSImage?
    @State private var loadedKey: String = ""

    private var bucketedPixelSize: Int {
        StudioTheme.quantizedThumbnailSize(for: maxPixelSize)
    }

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.medium)
                        .aspectRatio(contentMode: contentMode)
                        .transition(animationsEnabled ? .opacity : .identity)
                } else {
                    StudioShimmerPlaceholder(animationsEnabled: animationsEnabled)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: "\(source.canonicalKey)@\(bucketedPixelSize)") {
                let key = "\(source.canonicalKey)@\(bucketedPixelSize)"
                if loadedKey == key, image != nil { return }
                let loaded = await imageLoader.loadThumbnail(for: source, maxPixelSize: bucketedPixelSize)
                if !Task.isCancelled {
                    if animationsEnabled {
                        withAnimation(.easeOut(duration: 0.14)) {
                            self.image = loaded
                            self.loadedKey = key
                        }
                    } else {
                        self.image = loaded
                        self.loadedKey = key
                    }
                }
            }
    }
}

/// Crisp drag preview showing the primary thumbnail and a stacked multi-selection count pill when dragging >1 items.
struct DragThumbnailPreviewView: View {
    let leadItem: MediaItem
    let totalCount: Int
    let imageLoader: ImageLoaderService

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ZStack {
                if totalCount > 1 {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.55))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
                        )
                        .frame(width: 84, height: 64)
                        .rotationEffect(.degrees(-5))
                        .offset(x: -4, y: 4)
                }

                AsyncThumbnailImage(
                    source: leadItem.source,
                    maxPixelSize: 256,
                    imageLoader: imageLoader,
                    contentMode: .fill,
                    animationsEnabled: false
                )
                .frame(width: 88, height: 66)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(StudioTheme.accentCyan, lineWidth: 1.5)
                )
                .shadow(color: .black.opacity(0.4), radius: 6, x: 0, y: 3)
            }
            .padding(6)

            if totalCount > 1 {
                Text("\(totalCount)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(StudioTheme.accentCyan))
                    .shadow(color: .black.opacity(0.45), radius: 3, x: 0, y: 1)
            }
        }
        .frame(width: 88, height: 68)
    }
}

/// Helper to create & extract drag payloads (internal LoopView media IDs AND native file URLs) reliably across AppKit & SwiftUI.
enum DropURLHelper {
    static let mediaIDsPrefix = "loopview-media-ids:"

    /// Creates a dual-representation `NSItemProvider` carrying BOTH:
    /// 1. `UTType.utf8PlainText` (`"loopview-media-ids:[...]"` for multi-selection & ZIP/CBZ archive entries), and
    /// 2. `UTType.fileURL` (when file-backed, so `CanvasNSView`, other windows, and Finder also accept the drag).
    static func makeItemProvider(for items: [MediaItem]) -> NSItemProvider {
        let ids = items.map(\.id)
        let jsonData = (try? JSONEncoder().encode(ids)) ?? Data("[]".utf8)
        let jsonText = String(data: jsonData, encoding: .utf8) ?? "[]"
        let payload = mediaIDsPrefix + jsonText

        let provider = NSItemProvider()
        if let payloadData = payload.data(using: .utf8) {
            provider.registerDataRepresentation(
                forTypeIdentifier: UTType.utf8PlainText.identifier,
                visibility: .all
            ) { completion in
                completion(payloadData, nil)
                return nil
            }
        }
        if let firstFileURL = items.first?.source.fileURL {
            provider.registerDataRepresentation(
                forTypeIdentifier: UTType.fileURL.identifier,
                visibility: .all
            ) { completion in
                completion(firstFileURL.dataRepresentation, nil)
                return nil
            }
        }
        provider.suggestedName = items.first?.name
        return provider
    }

    static func extractURLs(from providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) -> Bool {
        let validProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            || $0.hasItemConformingToTypeIdentifier("public.file-url")
        }
        guard !validProviders.isEmpty else { return false }

        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []

        for provider in validProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                } else if let url = item as? URL {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                } else if let nsURL = item as? NSURL, let url = nsURL as URL? {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                }
            }
        }

        group.notify(queue: .main) {
            Task { @MainActor in
                completion(urls)
            }
        }
        return true
    }

    private final class DropPayloadCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: [String] = []
        private var urls: [URL] = []

        func appendIDs(_ newIDs: [String]) {
            lock.lock()
            ids.append(contentsOf: newIDs)
            lock.unlock()
        }

        func appendURL(_ url: URL) {
            lock.lock()
            urls.append(url)
            lock.unlock()
        }

        func snapshot() -> (ids: [String], urls: [URL]) {
            lock.lock()
            defer { lock.unlock() }
            return (ids, urls)
        }
    }

    /// Reliably extracts internal `"loopview-media-ids:[...]"` (via `loadObject(ofClass: NSString.self)` + UTF-8 fallback)
    /// AND/OR Finder file URLs, routing them onto Canvas cleanly with instant feedback.
    @MainActor
    static func handleCanvasDrop(
        providers: [NSItemProvider],
        store: AppStore,
        switchToCanvas: Bool = false
    ) -> Bool {
        guard !providers.isEmpty else { return false }

        let group = DispatchGroup()
        let collector = DropPayloadCollector()
        var handledAnyProvider = false

        for provider in providers {
            let canLoadString = provider.canLoadObject(ofClass: NSString.self)
                || provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
            let canLoadURL = provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                || provider.hasItemConformingToTypeIdentifier("public.file-url")

            if canLoadString {
                handledAnyProvider = true
                group.enter()
                loadPayloadString(from: provider) { rawString in
                    defer { group.leave() }
                    if let text = rawString, text.hasPrefix(mediaIDsPrefix) {
                        let jsonPart = String(text.dropFirst(mediaIDsPrefix.count))
                        if let data = jsonPart.data(using: .utf8),
                           let ids = try? JSONDecoder().decode([String].self, from: data),
                           !ids.isEmpty {
                            collector.appendIDs(ids)
                        }
                    }
                }
            }

            if canLoadURL {
                handledAnyProvider = true
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    defer { group.leave() }
                    if let url = decodeFileURL(from: item) {
                        collector.appendURL(url)
                    }
                }
            }
        }

        guard handledAnyProvider else { return false }

        group.notify(queue: .main) {
            let result = collector.snapshot()
            Task { @MainActor in
                if !result.ids.isEmpty {
                    let idSet = Set(result.ids)
                    let matched = store.allItems.filter { idSet.contains($0.id) }
                    if !matched.isEmpty {
                        store.addMediaItemsToCanvas(
                            matched,
                            switchToCanvas: switchToCanvas,
                            showFeedback: true,
                            autoFit: store.board.items.isEmpty || switchToCanvas
                        )
                        return
                    }
                }
                if !result.urls.isEmpty {
                    store.addURLsToCanvas(
                        result.urls,
                        autoFitIfEmptyOrRequested: switchToCanvas || store.board.items.isEmpty,
                        showFeedback: true
                    )
                    if switchToCanvas {
                        store.workspaceMode = .canvas
                    }
                }
            }
        }
        return true
    }

    private static func loadPayloadString(from provider: NSItemProvider, completion: @escaping @Sendable (String?) -> Void) {
        if provider.canLoadObject(ofClass: NSString.self) {
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                if let ns = object as? NSString {
                    completion(ns as String)
                } else {
                    completion(nil)
                }
            }
        } else {
            let typeID = provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier)
                ? UTType.utf8PlainText.identifier
                : UTType.plainText.identifier
            provider.loadDataRepresentation(forTypeIdentifier: typeID) { data, _ in
                if let data, let s = String(data: data, encoding: .utf8) {
                    completion(s)
                } else {
                    completion(nil)
                }
            }
        }
    }

    private static func decodeFileURL(from item: NSSecureCoding?) -> URL? {
        if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
            return url
        }
        if let url = item as? URL {
            return url
        }
        if let nsURL = item as? NSURL {
            return nsURL as URL
        }
        return nil
    }
}
