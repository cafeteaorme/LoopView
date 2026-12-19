import CoreGraphics
import Foundation

// MARK: - Window Frame & Session Snapshot

public struct WindowFrameRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(_ rect: CGRect) {
        self.x = Double(rect.origin.x)
        self.y = Double(rect.origin.y)
        self.width = Double(rect.size.width)
        self.height = Double(rect.size.height)
    }

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

public struct SessionSnapshot: Codable, Equatable, Sendable {
    public var lastContainerPath: String?
    public var isArchiveContainer: Bool
    public var lastSelectedFilename: String?
    public var workspaceMode: AppWorkspaceMode
    public var browserSplitRatio: Double
    public var windowFrame: WindowFrameRect?
    public var hasAutosavedCanvas: Bool
    public var savedAt: Date

    public init(
        lastContainerPath: String? = nil,
        isArchiveContainer: Bool = false,
        lastSelectedFilename: String? = nil,
        workspaceMode: AppWorkspaceMode = .browser,
        browserSplitRatio: Double = 0.58,
        windowFrame: WindowFrameRect? = nil,
        hasAutosavedCanvas: Bool = false,
        savedAt: Date = Date()
    ) {
        self.lastContainerPath = lastContainerPath
        self.isArchiveContainer = isArchiveContainer
        self.lastSelectedFilename = lastSelectedFilename
        self.workspaceMode = workspaceMode
        self.browserSplitRatio = min(max(browserSplitRatio, 0.25), 0.80)
        self.windowFrame = windowFrame
        self.hasAutosavedCanvas = hasAutosavedCanvas
        self.savedAt = savedAt
    }
}

// MARK: - Session Store & Canvas Autosave

/// Persists workspace session metadata and debounced canvas board autosave draft under Application Support
/// using a dedicated background serial I/O queue so MainActor is never blocked by disk writes.
public final class SessionStore: @unchecked Sendable {
    public static let shared = SessionStore()

    public let baseDirectoryURL: URL
    public let sessionFileURL: URL
    public let autosaveBoardURL: URL

    private let ioQueue = DispatchQueue(label: "com.ayanamid.loopview.sessionIO", qos: .utility)

    public init(directoryURL: URL? = nil) {
        if let custom = directoryURL {
            self.baseDirectoryURL = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.baseDirectoryURL = appSupport.appendingPathComponent("LoopView", isDirectory: true)
        }
        self.sessionFileURL = baseDirectoryURL.appendingPathComponent("session.json")
        self.autosaveBoardURL = baseDirectoryURL.appendingPathComponent("autosave_board.looop")
    }

    public func loadSession() -> SessionSnapshot? {
        ioQueue.sync {
            guard FileManager.default.fileExists(atPath: sessionFileURL.path),
                  let data = try? Data(contentsOf: sessionFileURL) else {
                return nil
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try? decoder.decode(SessionSnapshot.self, from: data)
        }
    }

    /// Asynchronously writes the session snapshot on a background serial queue (non-blocking for MainActor).
    /// Because `loadSession()` serializes on the same queue, subsequent reads always observe the write cleanly.
    public func saveSession(_ snapshot: SessionSnapshot) {
        let dir = baseDirectoryURL
        let file = sessionFileURL
        ioQueue.async {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(snapshot) {
                try? data.write(to: file, options: .atomic)
            }
        }
    }

    /// Updates only the window frame on disk off the main thread without blocking window resize/move events.
    public func updateWindowFrameAsync(_ frame: WindowFrameRect, fallbackSnapshot: SessionSnapshot) {
        let dir = baseDirectoryURL
        let file = sessionFileURL
        ioQueue.async {
            var snapshot = fallbackSnapshot
            if FileManager.default.fileExists(atPath: file.path),
               let existingData = try? Data(contentsOf: file) {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                if let existing = try? decoder.decode(SessionSnapshot.self, from: existingData) {
                    snapshot = existing
                }
            }
            snapshot.windowFrame = frame
            snapshot.savedAt = Date()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(snapshot) {
                try? data.write(to: file, options: .atomic)
            }
        }
    }

    public func flushSync() {
        ioQueue.sync {}
    }

    public func clearSession() {
        let file = sessionFileURL
        ioQueue.async {
            try? FileManager.default.removeItem(at: file)
        }
    }

    public func saveAutosaveBoard(_ board: CanvasBoardDocument) {
        let dir = baseDirectoryURL
        let file = autosaveBoardURL
        ioQueue.async {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? CanvasBoardStore.shared.save(board: board, to: file, embedImages: false)
        }
    }

    public func loadAutosaveBoard() -> CanvasBoardDocument? {
        ioQueue.sync {
            guard FileManager.default.fileExists(atPath: autosaveBoardURL.path) else {
                return nil
            }
            return try? CanvasBoardStore.shared.load(from: autosaveBoardURL)
        }
    }

    public func clearAutosaveBoard() {
        let file = autosaveBoardURL
        ioQueue.async {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
