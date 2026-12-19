import AppKit
import Combine
import CryptoKit
import Foundation

// MARK: - GitHub Release Models

public struct ReleaseAsset: Codable, Equatable, Sendable {
    public let name: String
    public let browserDownloadURL: URL
    public let size: Int64
    public let contentType: String

    public init(name: String, browserDownloadURL: URL, size: Int64 = 0, contentType: String = "") {
        self.name = name
        self.browserDownloadURL = browserDownloadURL
        self.size = size
        self.contentType = contentType
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
        case contentType = "content_type"
    }
}

public struct ReleaseInfo: Codable, Equatable, Sendable {
    public let tagName: String
    public let version: String
    public let name: String
    public let body: String
    public let htmlURL: URL
    public let publishedAt: Date?
    public let downloadAsset: ReleaseAsset?
    public let checksumAsset: ReleaseAsset?

    public init(
        tagName: String,
        version: String,
        name: String,
        body: String,
        htmlURL: URL,
        publishedAt: Date? = nil,
        downloadAsset: ReleaseAsset? = nil,
        checksumAsset: ReleaseAsset? = nil
    ) {
        self.tagName = tagName
        self.version = version
        self.name = name
        self.body = body
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
        self.downloadAsset = downloadAsset
        self.checksumAsset = checksumAsset
    }
}

public enum UpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(current: String)
    case available(ReleaseInfo)
    case downloading(progress: Double, release: ReleaseInfo)
    case readyToInstall(downloadedURL: URL, release: ReleaseInfo, sha256Verified: Bool)
    case installing
    case failed(String)

    public var hasUpdateAvailable: Bool {
        switch self {
        case .available, .downloading, .readyToInstall:
            return true
        default:
            return false
        }
    }
}

// MARK: - GitHub API DTO

private struct GitHubReleasePayload: Decodable {
    let tag_name: String
    let name: String?
    let body: String?
    let html_url: String
    let published_at: String?
    let draft: Bool?
    let prerelease: Bool?
    let assets: [ReleaseAsset]?
}

// MARK: - Download Delegate Bridge

private final class UpdateDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private let onFinish: @Sendable (Result<URL, Error>) -> Void
    private let destinationURL: URL
    private let throttleLock = NSLock()
    private var lastReportedProgress: Double = -1.0
    private var lastReportedTime: CFAbsoluteTime = 0

    init(
        destinationURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void,
        onFinish: @escaping @Sendable (Result<URL, Error>) -> Void
    ) {
        self.destinationURL = destinationURL
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let ratio = min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
        let now = CFAbsoluteTimeGetCurrent()

        throttleLock.lock()
        let deltaProgress = ratio - lastReportedProgress
        let deltaTime = now - lastReportedTime
        let shouldEmit = ratio >= 1.0 || lastReportedProgress < 0 || deltaProgress >= 0.01 || deltaTime >= 0.10
        if shouldEmit {
            lastReportedProgress = ratio
            lastReportedTime = now
        }
        throttleLock.unlock()

        if shouldEmit {
            onProgress(ratio)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
            onFinish(.success(destinationURL))
        } catch {
            onFinish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            onFinish(.failure(error))
        }
    }
}

// MARK: - Update Service

/// Self-hosted GitHub Releases updater with semver comparison, SHA256 verification, and safe atomic macOS app swap.
@MainActor
public final class UpdateService: ObservableObject {
    public static let shared = UpdateService()

    public nonisolated static let repositoryOwner = "cafeteaorme"
    public nonisolated static let repositoryName = "LoopView"
    public nonisolated static let expectedBundleIdentifier = "com.ayanamid.loopview"
    public nonisolated static let repositoryURL = URL(string: "https://github.com/cafeteaorme/LoopView")!
    public nonisolated static let releasesPageURL = URL(string: "https://github.com/cafeteaorme/LoopView/releases")!
    public nonisolated static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/cafeteaorme/LoopView/releases/latest")!

    @Published public private(set) var state: UpdateState = .idle
    @Published public private(set) var lastCheckedAt: Date?

    public let currentVersion: String
    private var downloadSession: URLSession?
    private var downloadTask: URLSessionDownloadTask?
    private var downloadDelegate: UpdateDownloadDelegate?
    private var lastDownloadedURL: URL?

    public init(currentVersion: String? = nil) {
        if let explicit = currentVersion, !explicit.isEmpty {
            self.currentVersion = explicit
        } else if let infoVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                  !infoVersion.isEmpty {
            self.currentVersion = infoVersion
        } else {
            self.currentVersion = "1.6.0"
        }
    }

    // MARK: - Semver Comparison (Pure & Testable)

    /// Returns `true` if `candidate` is strictly newer than `current` according to semantic versioning.
    public nonisolated static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        let a = parseSemver(candidate)
        let b = parseSemver(current)

        let maxCount = max(a.core.count, b.core.count)
        for i in 0..<maxCount {
            let av = i < a.core.count ? a.core[i] : 0
            let bv = i < b.core.count ? b.core[i] : 0
            if av != bv {
                return av > bv
            }
        }

        // Core versions equal: release (no prerelease) is newer than prerelease
        switch (a.prerelease, b.prerelease) {
        case (nil, nil):
            return false
        case (nil, .some):
            return true
        case (.some, nil):
            return false
        case (.some(let ap), .some(let bp)):
            return ap.localizedStandardCompare(bp) == .orderedDescending
        }
    }

    private nonisolated static func parseSemver(_ raw: String) -> (core: [Int], prerelease: String?) {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("v") || cleaned.hasPrefix("V") {
            cleaned.removeFirst()
        }
        // Strip build metadata (+...)
        if let plusIdx = cleaned.firstIndex(of: "+") {
            cleaned = String(cleaned[..<plusIdx])
        }
        let parts = cleaned.split(separator: "-", maxSplits: 1)
        let coreStr = String(parts.first ?? "")
        let prerelease = parts.count > 1 ? String(parts[1]) : nil
        let core = coreStr.split(separator: ".").map { Int($0) ?? 0 }
        return (core.isEmpty ? [0] : core, prerelease)
    }

    // MARK: - Asset Selection & SHA256 Helpers

    public nonisolated static func selectBestAsset(from assets: [ReleaseAsset]) -> (download: ReleaseAsset?, checksum: ReleaseAsset?) {
        let lower = assets.map { ($0, $0.name.lowercased()) }

        let download: ReleaseAsset? =
            lower.first(where: { $0.1.hasSuffix(".dmg") && $0.1.contains("arm64") })?.0
            ?? lower.first(where: { $0.1.hasSuffix(".dmg") })?.0
            ?? lower.first(where: { $0.1.hasSuffix(".zip") && $0.1.contains("arm64") })?.0
            ?? lower.first(where: { $0.1.hasSuffix(".zip") })?.0

        var checksum: ReleaseAsset? = nil
        if let dl = download {
            let exactSha = "\(dl.name.lowercased()).sha256"
            checksum = lower.first(where: { $0.1 == exactSha })?.0
                ?? lower.first(where: { $0.1.hasSuffix(".sha256") && $0.1.contains("arm64") })?.0
                ?? lower.first(where: { $0.1.hasSuffix(".sha256") || $0.1.contains("sha256sum") })?.0
        }
        return (download, checksum)
    }

    public nonisolated static func parseSHA256(from text: String, expectedFilename: String? = nil) -> String? {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if let filename = expectedFilename?.lowercased() {
            for line in lines where line.lowercased().contains(filename) {
                if let hash = extractHex64(from: line) {
                    return hash
                }
            }
        }
        for line in lines {
            if let hash = extractHex64(from: line) {
                return hash
            }
        }
        return nil
    }

    private nonisolated static func extractHex64(from line: String) -> String? {
        let tokens = line.split(whereSeparator: { $0.isWhitespace })
        for token in tokens {
            let s = String(token).lowercased()
            if s.count == 64 && s.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) {
                return s
            }
        }
        return nil
    }

    public nonisolated static func computeSHA256(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        while autoreleasepool(invoking: {
            guard let chunk = try? handle.read(upToCount: 1_048_576), !chunk.isEmpty else {
                return false
            }
            hasher.update(data: chunk)
            return true
        }) {}

        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Check & Download

    public func checkForUpdates(silent: Bool = false) {
        if case .checking = state { return }
        if case .downloading = state { return }
        if case .installing = state { return }

        if !silent {
            state = .checking
        }

        let currentVer = currentVersion
        Task {
            do {
                var request = URLRequest(url: Self.latestReleaseAPIURL)
                request.timeoutInterval = 15
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("LoopView/\(currentVer)", forHTTPHeaderField: "User-Agent")

                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    if !silent {
                        state = .failed("Invalid server response")
                    }
                    return
                }

                lastCheckedAt = Date()

                if http.statusCode == 404 {
                    // Repository has no published releases yet
                    state = silent ? .idle : .upToDate(current: currentVer)
                    return
                }

                guard (200...299).contains(http.statusCode) else {
                    if !silent {
                        state = .failed("GitHub API HTTP \(http.statusCode)")
                    }
                    return
                }

                let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
                if payload.draft == true {
                    state = silent ? .idle : .upToDate(current: currentVer)
                    return
                }

                let normalizedVersion = payload.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                let assets = payload.assets ?? []
                let selected = Self.selectBestAsset(from: assets)
                let publishedDate = payload.published_at.flatMap { ISO8601DateFormatter().date(from: $0) }
                let release = ReleaseInfo(
                    tagName: payload.tag_name,
                    version: normalizedVersion,
                    name: payload.name ?? payload.tag_name,
                    body: payload.body ?? "",
                    htmlURL: URL(string: payload.html_url) ?? Self.releasesPageURL,
                    publishedAt: publishedDate,
                    downloadAsset: selected.download,
                    checksumAsset: selected.checksum
                )

                if Self.isNewerVersion(release.version, than: currentVer) {
                    state = .available(release)
                    if SettingsStore.shared.settings.autoDownloadUpdates, release.downloadAsset != nil {
                        downloadUpdate(release)
                    }
                } else {
                    state = silent ? .idle : .upToDate(current: currentVer)
                }
            } catch {
                if !silent {
                    state = .failed(error.localizedDescription)
                }
            }
        }
    }

    public func downloadUpdate(_ release: ReleaseInfo) {
        guard let asset = release.downloadAsset else {
            openReleasesPage()
            return
        }

        cancelDownload()
        state = .downloading(progress: 0.0, release: release)

        let cacheDir = Self.updatesCacheDirectory()
        let destinationURL = cacheDir.appendingPathComponent(asset.name)

        let delegate = UpdateDownloadDelegate(
            destinationURL: destinationURL,
            onProgress: { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if case .downloading(_, let rel) = self.state {
                        self.state = .downloading(progress: progress, release: rel)
                    }
                }
            },
            onFinish: { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.downloadTask = nil
                    self.downloadSession?.finishTasksAndInvalidate()
                    self.downloadSession = nil
                    self.downloadDelegate = nil

                    switch result {
                    case .success(let fileURL):
                        self.lastDownloadedURL = fileURL
                        await self.verifyDownloadedUpdate(fileURL: fileURL, release: release)
                    case .failure(let error):
                        let nsErr = error as NSError
                        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                            self.state = .available(release)
                        } else {
                            self.state = .failed(error.localizedDescription)
                        }
                    }
                }
            }
        )

        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        var request = URLRequest(url: asset.browserDownloadURL)
        request.setValue("LoopView/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let task = session.downloadTask(with: request)
        self.downloadDelegate = delegate
        self.downloadSession = session
        self.downloadTask = task
        task.resume()
    }

    public func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        downloadSession?.invalidateAndCancel()
        downloadSession = nil
        downloadDelegate = nil
    }

    private func verifyDownloadedUpdate(fileURL: URL, release: ReleaseInfo) async {
        guard let checksumAsset = release.checksumAsset else {
            state = .readyToInstall(downloadedURL: fileURL, release: release, sha256Verified: false)
            return
        }

        do {
            var request = URLRequest(url: checksumAsset.browserDownloadURL)
            request.timeoutInterval = 15
            request.setValue("LoopView/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let text = String(data: data, encoding: .utf8),
                  let expectedHash = Self.parseSHA256(from: text, expectedFilename: release.downloadAsset?.name) else {
                state = .readyToInstall(downloadedURL: fileURL, release: release, sha256Verified: false)
                return
            }

            let actualHash = try await Task.detached(priority: .userInitiated) {
                try Self.computeSHA256(of: fileURL)
            }.value

            if actualHash.lowercased() == expectedHash.lowercased() {
                state = .readyToInstall(downloadedURL: fileURL, release: release, sha256Verified: true)
            } else {
                try? FileManager.default.removeItem(at: fileURL)
                state = .failed("SHA256 verification mismatch")
            }
        } catch {
            // Checksum asset failed to fetch — still allow explicit user reveal/install marked unverified
            state = .readyToInstall(downloadedURL: fileURL, release: release, sha256Verified: false)
        }
    }

    // MARK: - Safe Install & Relaunch

    public func installAndRelaunch() {
        guard case .readyToInstall(let downloadedURL, _, _) = state else { return }
        state = .installing

        Task.detached(priority: .userInitiated) {
            do {
                let prepared = try Self.extractAppFromPackage(downloadedURL)
                try Self.validateAppBundle(at: prepared.appURL)
                try Self.launchDetachedSwapScript(
                    sourceAppURL: prepared.appURL,
                    mountPointToDetach: prepared.mountPoint,
                    tempDirToClean: prepared.tempDir
                )
                await MainActor.run {
                    NSApp.terminate(nil)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.state = .failed(error.localizedDescription)
                }
            }
        }
    }

    public func revealDownloadedInFinder() {
        if case .readyToInstall(let url, _, _) = state {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else if let url = lastDownloadedURL, FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    public func openReleasesPage() {
        NSWorkspace.shared.open(Self.releasesPageURL)
    }

    // MARK: - Package Extraction & Swap Helpers

    private static func updatesCacheDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return caches
            .appendingPathComponent("LoopView", isDirectory: true)
            .appendingPathComponent("Updates", isDirectory: true)
    }

    private struct ExtractedPackage {
        let appURL: URL
        let mountPoint: URL?
        let tempDir: URL?
    }

    private nonisolated static func extractAppFromPackage(_ packageURL: URL) throws -> ExtractedPackage {
        let ext = packageURL.pathExtension.lowercased()
        let fm = FileManager.default

        if ext == "dmg" {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            proc.arguments = ["attach", "-nobrowse", "-readonly", "-plist", packageURL.path]
            let stdout = Pipe()
            proc.standardOutput = stdout
            proc.standardError = Pipe()
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else {
                throw NSError(domain: "UpdateService", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to mount DMG"])
            }

            let plistData = stdout.fileHandleForReading.readDataToEndOfFile()
            guard let plist = try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
                  let entities = plist["system-entities"] as? [[String: Any]],
                  let mountPath = entities.compactMap({ $0["mount-point"] as? String }).first else {
                throw NSError(domain: "UpdateService", code: 2, userInfo: [NSLocalizedDescriptionKey: "No mount point found in DMG"])
            }

            let mountURL = URL(fileURLWithPath: mountPath)
            guard let appURL = findAppBundle(in: mountURL) else {
                throw NSError(domain: "UpdateService", code: 3, userInfo: [NSLocalizedDescriptionKey: "No .app bundle found inside DMG"])
            }
            return ExtractedPackage(appURL: appURL, mountPoint: mountURL, tempDir: nil)
        } else if ext == "zip" {
            let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("looop_update_\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            proc.arguments = ["-xk", packageURL.path, tempDir.path]
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else {
                throw NSError(domain: "UpdateService", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to extract ZIP"])
            }
            guard let appURL = findAppBundle(in: tempDir) else {
                throw NSError(domain: "UpdateService", code: 5, userInfo: [NSLocalizedDescriptionKey: "No .app bundle found inside ZIP"])
            }
            return ExtractedPackage(appURL: appURL, mountPoint: nil, tempDir: tempDir)
        } else {
            throw NSError(domain: "UpdateService", code: 6, userInfo: [NSLocalizedDescriptionKey: "Unsupported update package format"])
        }
    }

    private nonisolated static func findAppBundle(in directory: URL) -> URL? {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return nil }
        return items.first(where: { $0.pathExtension.lowercased() == "app" })
    }

    private nonisolated static func validateAppBundle(at appURL: URL) throws {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bundleID = dict["CFBundleIdentifier"] as? String,
              bundleID == expectedBundleIdentifier else {
            throw NSError(
                domain: "UpdateService",
                code: 7,
                userInfo: [NSLocalizedDescriptionKey: "Bundle identifier mismatch; refusing to install"]
            )
        }
    }

    private nonisolated static func launchDetachedSwapScript(
        sourceAppURL: URL,
        mountPointToDetach: URL?,
        tempDirToClean: URL?
    ) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let targetApp = "/Applications/LoopView.app"
        let backupApp = "/Applications/.LoopView.app.rollback"
        let scriptURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("looop_apply_update_\(pid).sh")

        let qSrc = shellQuote(sourceAppURL.path)
        let qDst = shellQuote(targetApp)
        let qBak = shellQuote(backupApp)
        let qMount = mountPointToDetach.map { shellQuote($0.path) } ?? ""
        let qTemp = tempDirToClean.map { shellQuote($0.path) } ?? ""
        let qScript = shellQuote(scriptURL.path)

        let script = """
        #!/bin/sh
        PID=\(pid)
        while kill -0 "$PID" 2>/dev/null; do
          sleep 0.2
        done
        rm -rf \(qBak)
        if [ -d \(qDst) ]; then
          mv \(qDst) \(qBak) || exit 1
        fi
        if /usr/bin/ditto \(qSrc) \(qDst); then
          rm -rf \(qBak)
        else
          rm -rf \(qDst)
          if [ -d \(qBak) ]; then
            mv \(qBak) \(qDst)
          fi
          exit 1
        fi
        \(qMount.isEmpty ? "" : "/usr/bin/hdiutil detach \(qMount) -quiet || true")
        \(qTemp.isEmpty ? "" : "rm -rf \(qTemp) || true")
        /usr/bin/open -n \(qDst)
        rm -f \(qScript)
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [scriptURL.path]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
    }

    private nonisolated static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
