import AppKit
import Combine
import Foundation

/// Centralized customizable keyboard shortcut manager with conflict detection and UserDefaults persistence.
@MainActor
public final class ShortcutManager: ObservableObject {
    public static let shared = ShortcutManager()

    @Published public private(set) var overrides: [ShortcutAction: KeyCombo] = [:]

    private let userDefaults: UserDefaults
    private let storageKey: String

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = "com.ayanamid.loooooopictures.shortcuts.v1"
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
        loadFromDefaults()
    }

    // MARK: - Lookup & Mutation

    public func combo(for action: ShortcutAction) -> KeyCombo {
        overrides[action] ?? action.defaultCombo
    }

    public func isCustomized(_ action: ShortcutAction) -> Bool {
        guard let custom = overrides[action] else { return false }
        return custom != action.defaultCombo
    }

    public func setCombo(_ combo: KeyCombo, for action: ShortcutAction) {
        if combo == action.defaultCombo {
            overrides.removeValue(forKey: action)
        } else {
            overrides[action] = combo
        }
        saveToDefaults()
    }

    public func resetAction(_ action: ShortcutAction) {
        overrides.removeValue(forKey: action)
        saveToDefaults()
    }

    public func resetAll() {
        overrides.removeAll()
        saveToDefaults()
    }

    // MARK: - Conflict Detection & Matching

    /// Returns any other actions whose active shortcut collides with `combo` in an overlapping scope.
    public func conflicts(for combo: KeyCombo, excluding action: ShortcutAction) -> [ShortcutAction] {
        ShortcutAction.allCases.filter { other in
            guard other != action else { return false }
            guard action.scope.conflicts(with: other.scope) else { return false }
            return self.combo(for: other) == combo
        }
    }

    /// Matches an AppKit `NSEvent` against active shortcuts, optionally filtered to a set of allowed actions.
    public func matchAction(
        for event: NSEvent,
        allowedActions: Set<ShortcutAction>? = nil
    ) -> ShortcutAction? {
        guard let pressed = KeyCombo(event: event) else { return nil }
        return matchAction(for: pressed, allowedActions: allowedActions)
    }

    /// Matches a `KeyCombo` directly against active shortcuts (also convenient for unit testing).
    public func matchAction(
        for combo: KeyCombo,
        allowedActions: Set<ShortcutAction>? = nil
    ) -> ShortcutAction? {
        let candidates: [ShortcutAction]
        if let allowed = allowedActions {
            candidates = ShortcutAction.allCases.filter { allowed.contains($0) }
        } else {
            candidates = ShortcutAction.allCases
        }

        // Prefer mode-scoped actions over global actions if both share a key
        if let scopedMatch = candidates.first(where: { $0.scope != .global && self.combo(for: $0) == combo }) {
            return scopedMatch
        }
        return candidates.first(where: { self.combo(for: $0) == combo })
    }

    // MARK: - Persistence

    private func loadFromDefaults() {
        guard let data = userDefaults.data(forKey: storageKey),
              let rawDict = try? JSONDecoder().decode([String: KeyCombo].self, from: data) else {
            return
        }
        var loaded: [ShortcutAction: KeyCombo] = [:]
        for (rawKey, combo) in rawDict {
            if let action = ShortcutAction(rawValue: rawKey), combo != action.defaultCombo {
                loaded[action] = combo
            }
        }
        overrides = loaded
    }

    private func saveToDefaults() {
        var rawDict: [String: KeyCombo] = [:]
        for (action, combo) in overrides {
            rawDict[action.rawValue] = combo
        }
        if let data = try? JSONEncoder().encode(rawDict) {
            userDefaults.set(data, forKey: storageKey)
        }
    }
}
