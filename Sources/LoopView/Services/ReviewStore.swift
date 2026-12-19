import AppKit
import Foundation

// MARK: - File Operation Undo Record

public enum FileOperationKind: String, Sendable {
    case trash
    case move
    case copy
}

public struct FileOperationRecord: Sendable {
    public let kind: FileOperationKind
    public let pairs: [(originalURL: URL, resultingURL: URL)]
    public let timestamp: Date

    public init(kind: FileOperationKind, pairs: [(originalURL: URL, resultingURL: URL)], timestamp: Date = Date()) {
        self.kind = kind
        self.pairs = pairs
        self.timestamp = timestamp
    }
}

// MARK: - Review Store & Safe File Operations

/// Persists review status, 0–5 star ratings, and color tags to `~/Library/Application Support/LoopView/reviews.json`
/// via non-blocking debounced background writes, and provides safe Finder recycle, move, copy, undo, and reveal operations.
public final class ReviewStore: @unchecked Sendable {
    public static let shared = ReviewStore()

    private let storageURL: URL
    private let lock = NSLock()
    private static let ioQueue = DispatchQueue(label: "com.ayanamid.loopview.reviewStoreIO", qos: .utility)
    private static let registryLock = NSLock()
    private static var pendingFlushHandlers: [String: () -> Void] = [:]
    private var records: [String: ReviewMetadata] = [:]
    private var undoStack: [FileOperationRecord] = []
    private var pendingSaveWorkItem: DispatchWorkItem?
    private var terminateObserver: NSObjectProtocol?

    public init(storageURL: URL? = nil) {
        if let custom = storageURL {
            self.storageURL = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.storageURL = appSupport
                .appendingPathComponent("LoopView", isDirectory: true)
                .appendingPathComponent("reviews.json")
        }
        // Flush any pending debounced write targeting this exact file path from another live instance
        Self.flushPendingWriter(for: self.storageURL)
        loadFromDisk()

        // Ensure any debounced review changes are flushed cleanly on app quit
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.flushSync()
        }
    }

    private static func registerPendingWriter(for url: URL, flush: @escaping () -> Void) {
        let key = url.standardizedFileURL.path
        registryLock.lock()
        pendingFlushHandlers[key] = flush
        registryLock.unlock()
    }

    private static func clearPendingWriter(for url: URL) {
        let key = url.standardizedFileURL.path
        registryLock.lock()
        pendingFlushHandlers.removeValue(forKey: key)
        registryLock.unlock()
    }

    private static func takePendingWriterFlag(for url: URL) -> Bool {
        let key = url.standardizedFileURL.path
        registryLock.lock()
        let existed = pendingFlushHandlers.removeValue(forKey: key) != nil
        registryLock.unlock()
        return existed
    }

    private static func flushPendingWriter(for url: URL) {
        let key = url.standardizedFileURL.path
        registryLock.lock()
        let handler = pendingFlushHandlers.removeValue(forKey: key)
        registryLock.unlock()
        handler?()
    }

    deinit {
        if let obs = terminateObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        let url = storageURL
        let finalRecords = records
        let workItem = pendingSaveWorkItem
        let hadPending = Self.takePendingWriterFlag(for: url)
        Self.ioQueue.sync {
            workItem?.cancel()
            if hadPending {
                Self.writeSnapshotSync(finalRecords, to: url)
            }
        }
    }

    // MARK: - Review Metadata CRUD (Single & Batch)

    public func metadata(for key: String) -> ReviewMetadata {
        lock.lock()
        defer { lock.unlock() }
        return records[key] ?? ReviewMetadata()
    }

    public func metadata(for source: MediaSource) -> ReviewMetadata {
        metadata(for: source.canonicalKey)
    }

    @discardableResult
    public func setStatus(_ status: ReviewStatus, for key: String) -> ReviewMetadata {
        update(keys: [key]) { $0.status = status }[key] ?? ReviewMetadata()
    }

    @discardableResult
    public func setStatus(_ status: ReviewStatus, forIDs keys: Set<String>) -> [String: ReviewMetadata] {
        update(keys: keys) { $0.status = status }
    }

    @discardableResult
    public func setRating(_ rating: Int, for key: String) -> ReviewMetadata {
        let clamped = min(max(rating, 0), 5)
        return update(keys: [key]) { $0.rating = clamped }[key] ?? ReviewMetadata()
    }

    @discardableResult
    public func setRating(_ rating: Int, forIDs keys: Set<String>) -> [String: ReviewMetadata] {
        let clamped = min(max(rating, 0), 5)
        return update(keys: keys) { $0.rating = clamped }
    }

    @discardableResult
    public func setColorTag(_ tag: ColorTag, for key: String) -> ReviewMetadata {
        update(keys: [key]) { $0.colorTag = tag }[key] ?? ReviewMetadata()
    }

    @discardableResult
    public func setColorTag(_ tag: ColorTag, forIDs keys: Set<String>) -> [String: ReviewMetadata] {
        update(keys: keys) { $0.colorTag = tag }
    }

    @discardableResult
    public func setMetadata(_ metadata: ReviewMetadata, for key: String) -> ReviewMetadata {
        lock.lock()
        if metadata.isEmpty {
            records.removeValue(forKey: key)
        } else {
            records[key] = metadata
        }
        lock.unlock()
        scheduleBackgroundSave()
        return metadata
    }

    public func allRecords() -> [String: ReviewMetadata] {
        lock.lock()
        defer { lock.unlock() }
        return records
    }

    public func clearAll() {
        lock.lock()
        records.removeAll()
        lock.unlock()
        scheduleBackgroundSave()
    }

    /// Synchronously flushes any pending debounced review writes to disk (for tests & app termination).
    public func flushSync() {
        Self.ioQueue.sync {
            pendingSaveWorkItem?.cancel()
            pendingSaveWorkItem = nil
            Self.clearPendingWriter(for: storageURL)
            let snapshot: [String: ReviewMetadata]
            lock.lock()
            snapshot = records
            lock.unlock()
            writeToDiskSync(snapshot)
        }
    }

    private func update(keys: Set<String>, mutate: (inout ReviewMetadata) -> Void) -> [String: ReviewMetadata] {
        guard !keys.isEmpty else { return [:] }
        let now = Date()
        var results: [String: ReviewMetadata] = [:]
        results.reserveCapacity(keys.count)

        lock.lock()
        for key in keys {
            var current = records[key] ?? ReviewMetadata()
            mutate(&current)
            current.updatedAt = now
            if current.isEmpty {
                records.removeValue(forKey: key)
            } else {
                records[key] = current
            }
            results[key] = current
        }
        lock.unlock()

        scheduleBackgroundSave()
        return results
    }

    private func loadFromDisk() {
        guard FileManager.default.fileExists(atPath: storageURL.path),
              let data = try? Data(contentsOf: storageURL) else {
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([String: ReviewMetadata].self, from: data) {
            lock.lock()
            records = decoded
            lock.unlock()
        }
    }

    private func scheduleBackgroundSave() {
        Self.registerPendingWriter(for: storageURL) { [weak self] in
            self?.flushSync()
        }
        Self.ioQueue.async { [weak self] in
            guard let self else { return }
            self.pendingSaveWorkItem?.cancel()
            let workItem = DispatchWorkItem { [weak self] in
                guard let self else { return }
                Self.clearPendingWriter(for: self.storageURL)
                let snapshot: [String: ReviewMetadata]
                self.lock.lock()
                snapshot = self.records
                self.lock.unlock()
                self.writeToDiskSync(snapshot)
            }
            self.pendingSaveWorkItem = workItem
            Self.ioQueue.asyncAfter(deadline: .now() + 0.15, execute: workItem)
        }
    }

    private func writeToDiskSync(_ snapshot: [String: ReviewMetadata]) {
        Self.writeSnapshotSync(snapshot, to: storageURL)
    }

    private static func writeSnapshotSync(_ snapshot: [String: ReviewMetadata], to storageURL: URL) {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }

    // MARK: - Safe File Operations (Trash / Move / Copy / Undo / Reveal)

    public var canUndoFileOperation: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !undoStack.isEmpty
    }

    /// Safely move files to macOS Trash via `NSWorkspace.shared.recycle` (falls back to `FileManager.trashItem`).
    public func recycleToTrash(urls: [URL]) async throws -> FileOperationRecord {
        let fileURLs = urls.filter { $0.isFileURL }
        guard !fileURLs.isEmpty else {
            return FileOperationRecord(kind: .trash, pairs: [])
        }

        let pairs: [(URL, URL)] = try await withCheckedThrowingContinuation { continuation in
            NSWorkspace.shared.recycle(fileURLs) { newURLs, error in
                if let error = error {
                    var fallbackPairs: [(URL, URL)] = []
                    for url in fileURLs {
                        var resulting: NSURL?
                        do {
                            try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
                            if let dst = resulting as URL? {
                                fallbackPairs.append((url, dst))
                            }
                        } catch {
                            continuation.resume(throwing: error)
                            return
                        }
                    }
                    if !fallbackPairs.isEmpty {
                        continuation.resume(returning: fallbackPairs)
                    } else {
                        continuation.resume(throwing: error)
                    }
                    return
                }

                let mapped = newURLs.map { ($0.key, $0.value) }
                continuation.resume(returning: mapped)
            }
        }

        let record = FileOperationRecord(kind: .trash, pairs: pairs)
        if !pairs.isEmpty {
            appendUndoRecord(record)
        }
        return record
    }

    private func appendUndoRecord(_ record: FileOperationRecord) {
        lock.lock()
        undoStack.append(record)
        lock.unlock()
    }

    /// Move files to a target directory with collision-safe unique naming and partial-failure undo tracking.
    public func moveFiles(urls: [URL], to destinationDirectory: URL) throws -> FileOperationRecord {
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)

        var pairs: [(URL, URL)] = []
        do {
            for src in urls where src.isFileURL {
                let dst = uniqueDestinationURL(in: destinationDirectory, filename: src.lastPathComponent)
                try fm.moveItem(at: src, to: dst)
                migrateReviewKey(from: src.standardizedFileURL.path, to: dst.standardizedFileURL.path)
                pairs.append((src, dst))
            }
        } catch {
            // Preserve undoability for any files already moved before the error occurred
            if !pairs.isEmpty {
                appendUndoRecord(FileOperationRecord(kind: .move, pairs: pairs))
            }
            throw error
        }

        let record = FileOperationRecord(kind: .move, pairs: pairs)
        if !pairs.isEmpty {
            appendUndoRecord(record)
        }
        return record
    }

    /// Copy files to a target directory with collision-safe unique naming and partial-failure undo tracking.
    public func copyFiles(urls: [URL], to destinationDirectory: URL) throws -> FileOperationRecord {
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)

        var pairs: [(URL, URL)] = []
        do {
            for src in urls where src.isFileURL {
                let dst = uniqueDestinationURL(in: destinationDirectory, filename: src.lastPathComponent)
                try fm.copyItem(at: src, to: dst)
                pairs.append((src, dst))
            }
        } catch {
            if !pairs.isEmpty {
                appendUndoRecord(FileOperationRecord(kind: .copy, pairs: pairs))
            }
            throw error
        }

        let record = FileOperationRecord(kind: .copy, pairs: pairs)
        if !pairs.isEmpty {
            appendUndoRecord(record)
        }
        return record
    }

    /// Undo the most recent trash/move/copy file operation.
    @discardableResult
    public func undoLastFileOperation() throws -> FileOperationRecord? {
        lock.lock()
        guard let record = undoStack.popLast() else {
            lock.unlock()
            return nil
        }
        lock.unlock()

        let fm = FileManager.default
        switch record.kind {
        case .trash, .move:
            for (original, resulting) in record.pairs.reversed() {
                guard fm.fileExists(atPath: resulting.path) else { continue }
                let restoreParent = original.deletingLastPathComponent()
                try fm.createDirectory(at: restoreParent, withIntermediateDirectories: true)
                let restoreTarget = fm.fileExists(atPath: original.path)
                    ? uniqueDestinationURL(in: restoreParent, filename: original.lastPathComponent)
                    : original
                try fm.moveItem(at: resulting, to: restoreTarget)
                if record.kind == .move {
                    migrateReviewKey(from: resulting.standardizedFileURL.path, to: restoreTarget.standardizedFileURL.path)
                }
            }
        case .copy:
            for (_, resulting) in record.pairs.reversed() {
                if fm.fileExists(atPath: resulting.path) {
                    try fm.removeItem(at: resulting)
                }
            }
        }
        return record
    }

    /// Reveal a file (or archive container) in macOS Finder.
    public func revealInFinder(source: MediaSource) {
        let targetURL: URL
        switch source {
        case .file(let url):
            targetURL = url
        case .archiveEntry(let archiveURL, _):
            targetURL = archiveURL
        }
        DispatchQueue.main.async {
            NSWorkspace.shared.activateFileViewerSelecting([targetURL])
        }
    }

    // MARK: - Helpers

    private func migrateReviewKey(from oldKey: String, to newKey: String) {
        lock.lock()
        let moved: Bool
        if let meta = records.removeValue(forKey: oldKey) {
            records[newKey] = meta
            moved = true
        } else {
            moved = false
        }
        lock.unlock()
        if moved {
            scheduleBackgroundSave()
        }
    }

    private func uniqueDestinationURL(in directory: URL, filename: String) -> URL {
        let fm = FileManager.default
        let candidate = directory.appendingPathComponent(filename)
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var index = 1
        while true {
            let nextName = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
            let nextURL = directory.appendingPathComponent(nextName)
            if !fm.fileExists(atPath: nextURL.path) {
                return nextURL
            }
            index += 1
        }
    }
}
