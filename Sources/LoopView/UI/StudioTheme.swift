import AppKit
import SwiftUI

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
}

/// Compact studio icon toggle / action button for toolbars and floating pills.
struct StudioIconButton: View {
    let systemImage: String
    let label: String
    var isActive: Bool = false
    var isDestructive: Bool = false
    var isDisabled: Bool = false
    var showTitle: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var isHovering = false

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
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.42 : 1.0)
        .help(label)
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

/// Async thumbnail loader with lightweight view-scoped caching backed by `ImageLoaderService`.
struct AsyncThumbnailImage: View {
    let source: MediaSource
    let maxPixelSize: Int
    let imageLoader: ImageLoaderService

    @State private var image: NSImage?
    @State private var loadedKey: String = ""

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.primary.opacity(0.05)
                    Image(systemName: "photo")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .task(id: "\(source.canonicalKey)@\(maxPixelSize)") {
            let key = "\(source.canonicalKey)@\(maxPixelSize)"
            if loadedKey == key, image != nil { return }
            let loaded = await imageLoader.loadThumbnail(for: source, maxPixelSize: maxPixelSize)
            if !Task.isCancelled {
                self.image = loaded
                self.loadedKey = key
            }
        }
    }
}

/// Helper to extract file URLs dropped onto SwiftUI drop zones.
enum DropURLHelper {
    static func extractURLs(from providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) -> Bool {
        let validProviders = providers.filter { $0.hasItemConformingToTypeIdentifier("public.file-url") }
        guard !validProviders.isEmpty else { return false }

        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []

        for provider in validProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                } else if let url = item as? URL {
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
}
