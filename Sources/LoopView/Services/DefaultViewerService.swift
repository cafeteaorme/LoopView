import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

// MARK: - Default Viewer Result

public struct DefaultViewerResult: Equatable, Sendable {
    public let succeeded: Int
    public let failed: Int
    public let total: Int

    public init(succeeded: Int, failed: Int, total: Int) {
        self.succeeded = succeeded
        self.failed = failed
        self.total = total
    }
}

// MARK: - Default macOS Image Viewer Service

/// Registers or restores LoopView as the macOS default application for standard image formats via `NSWorkspace`.
@MainActor
public final class DefaultViewerService: ObservableObject {
    public static let shared = DefaultViewerService()

    public static let managedImageContentTypes: [UTType] = {
        var types: [UTType] = [
            .jpeg,
            .png,
            .webP,
            .heic,
            .gif,
            .tiff,
            .bmp,
            .rawImage
        ]
        if let avif = UTType("public.avif") {
            types.append(avif)
        }
        return types
    }()

    public static let systemPreviewAppURL = URL(fileURLWithPath: "/System/Applications/Preview.app")

    @Published public private(set) var isDefaultViewer: Bool = false
    @Published public private(set) var isApplying: Bool = false

    public init() {
        self.isDefaultViewer = isLoopViewDefaultForCommonImages()
    }

    /// Resolves the running `.app` bundle URL, falling back to `/Applications/LoopView.app` during dev runs.
    public func resolvedLoopViewAppURL() -> URL {
        let mainURL = Bundle.main.bundleURL
        if mainURL.pathExtension.lowercased() == "app" {
            return mainURL.standardizedFileURL
        }
        let installedURL = URL(fileURLWithPath: "/Applications/LoopView.app")
        if FileManager.default.fileExists(atPath: installedURL.path) {
            return installedURL.standardizedFileURL
        }
        return mainURL.standardizedFileURL
    }

    /// Checks whether LoopView is currently the default viewer for both JPEG and PNG images.
    public func isLoopViewDefaultForCommonImages() -> Bool {
        let targetURL = resolvedLoopViewAppURL()
        let jpegHandler = NSWorkspace.shared.urlForApplication(toOpen: .jpeg)?.standardizedFileURL
        let pngHandler = NSWorkspace.shared.urlForApplication(toOpen: .png)?.standardizedFileURL

        if let jpegHandler, let pngHandler {
            let jpegMatches = jpegHandler == targetURL
                || Bundle(url: jpegHandler)?.bundleIdentifier == UpdateService.expectedBundleIdentifier
            let pngMatches = pngHandler == targetURL
                || Bundle(url: pngHandler)?.bundleIdentifier == UpdateService.expectedBundleIdentifier
            return jpegMatches && pngMatches
        }
        return false
    }

    @discardableResult
    public func refreshStatus() -> Bool {
        let status = isLoopViewDefaultForCommonImages()
        isDefaultViewer = status
        return status
    }

    /// Registers LoopView as default application for all managed image `UTType`s.
    public func setLoopViewAsDefault() async -> DefaultViewerResult {
        let appURL = resolvedLoopViewAppURL()
        return await applyDefaultApplication(appURL, for: Self.managedImageContentTypes)
    }

    /// Restores macOS built-in Preview.app as default application for all managed image `UTType`s.
    public func restoreSystemPreviewAsDefault() async -> DefaultViewerResult {
        return await applyDefaultApplication(Self.systemPreviewAppURL, for: Self.managedImageContentTypes)
    }

    private func applyDefaultApplication(_ appURL: URL, for contentTypes: [UTType]) async -> DefaultViewerResult {
        isApplying = true
        defer {
            isApplying = false
            _ = refreshStatus()
        }

        var succeeded = 0
        var failed = 0

        for utType in contentTypes {
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: appURL, toOpen: utType)
                succeeded += 1
            } catch {
                failed += 1
            }
        }

        return DefaultViewerResult(succeeded: succeeded, failed: failed, total: contentTypes.count)
    }
}
