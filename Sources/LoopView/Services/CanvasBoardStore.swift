import Foundation

public enum CanvasBoardStoreError: LocalizedError, Sendable {
    case invalidBoardData(URL)

    public var errorDescription: String? {
        switch self {
        case .invalidBoardData(let url):
            return "Unable to decode canvas board: \(url.lastPathComponent)"
        }
    }
}

/// Manages `.looop` JSON canvas board persistence and multi-step Undo/Redo history.
public final class CanvasBoardStore: @unchecked Sendable {
    public static let shared = CanvasBoardStore()

    private let lock = NSLock()
    private var undoStack: [CanvasBoardDocument] = []
    private var redoStack: [CanvasBoardDocument] = []
    private let maxHistoryCount: Int

    public init(maxHistoryCount: Int = 80) {
        self.maxHistoryCount = max(maxHistoryCount, 10)
    }

    // MARK: - Persistence (.looop)

    public func save(board: CanvasBoardDocument, to url: URL, embedImages: Bool = false) throws {
        var prepared = board
        prepared.updatedAt = Date()

        // Populate resilient bookmarks and optional embedded image data
        prepared.items = prepared.items.map { item in
            var copy = item
            if case .file(let fileURL) = item.source {
                if copy.bookmarkDataBase64 == nil,
                   let bookmark = try? fileURL.bookmarkData(
                    options: .minimalBookmark,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                   ) {
                    copy.bookmarkDataBase64 = bookmark.base64EncodedString()
                }
                if embedImages, copy.embeddedImageBase64 == nil,
                   let raw = try? Data(contentsOf: fileURL) {
                    copy.embeddedImageBase64 = raw.base64EncodedString()
                }
            } else if embedImages,
                      copy.embeddedImageBase64 == nil,
                      case .archiveEntry(let archiveURL, let entryPath) = item.source,
                      let raw = try? ArchiveService.shared.extractEntry(path: entryPath, from: archiveURL) {
                copy.embeddedImageBase64 = raw.base64EncodedString()
            }
            return copy
        }

        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(prepared)
        try data.write(to: url, options: .atomic)
    }

    public func load(from url: URL) throws -> CanvasBoardDocument {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var board = try? decoder.decode(CanvasBoardDocument.self, from: data) else {
            throw CanvasBoardStoreError.invalidBoardData(url)
        }

        // Resolve file bookmarks if any source file moved
        let fm = FileManager.default
        board.items = board.items.map { item in
            var copy = item
            if case .file(let originalURL) = item.source,
               !fm.fileExists(atPath: originalURL.path),
               let b64 = item.bookmarkDataBase64,
               let bookmarkData = Data(base64Encoded: b64) {
                var isStale = false
                if let resolved = try? URL(
                    resolvingBookmarkData: bookmarkData,
                    options: .withoutUI,
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                ), fm.fileExists(atPath: resolved.path) {
                    copy.source = .file(resolved)
                }
            }
            return copy
        }
        return board
    }

    // MARK: - Undo / Redo Stack

    public var canUndo: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !undoStack.isEmpty
    }

    public var canRedo: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !redoStack.isEmpty
    }

    public func recordSnapshot(_ board: CanvasBoardDocument) {
        lock.lock()
        defer { lock.unlock() }
        if undoStack.last == board { return }
        undoStack.append(board)
        if undoStack.count > maxHistoryCount {
            undoStack.removeFirst(undoStack.count - maxHistoryCount)
        }
        redoStack.removeAll()
    }

    public func undo(current: CanvasBoardDocument) -> CanvasBoardDocument? {
        lock.lock()
        defer { lock.unlock() }
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return previous
    }

    public func redo(current: CanvasBoardDocument) -> CanvasBoardDocument? {
        lock.lock()
        defer { lock.unlock() }
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        return next
    }

    public func clearHistory() {
        lock.lock()
        defer { lock.unlock() }
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
