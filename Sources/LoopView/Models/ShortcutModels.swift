import AppKit
import Foundation

// MARK: - Shortcut Category & Scope

public enum ShortcutCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case navigation
    case browserReview
    case canvas
    case viewTools
    case fileWindow

    public var id: String { rawValue }

    public var localizationKey: String {
        "shortcut.category.\(rawValue)"
    }
}

public enum ShortcutScope: String, Codable, Sendable {
    case global
    case browser
    case canvas

    public func conflicts(with other: ShortcutScope) -> Bool {
        if self == .global || other == .global {
            return true
        }
        return self == other
    }
}

// MARK: - Shortcut Actions (29 Actions)

public enum ShortcutAction: String, CaseIterable, Identifiable, Codable, Sendable {
    // Navigation / Modes
    case modeBrowser
    case modeCanvas
    case modeCompare
    case prevImage
    case nextImage
    case toggleBrowserFullPreview

    // Browser / Review
    case markApproved
    case markMaybe
    case markRejected
    case rate0
    case rate1
    case rate2
    case rate3
    case rate4
    case rate5
    case moveToTrash
    case sendToCanvas
    case compareSelected

    // Canvas
    case canvasFitScene
    case canvasGridArrange
    case canvasNormalizeSize
    case canvasRemoveSelected
    case canvasQuickPeek
    case toggleCanvasPureFullscreen

    // View / Tools
    case toggleInspector
    case toggleGrayscale
    case toggleColorPicker
    case toggleAlwaysOnTop

    // File / Window
    case showHelpGuide
    case newWindow
    case checkForUpdates

    public var id: String { rawValue }

    public var localizationKey: String {
        "shortcut.action.\(rawValue)"
    }

    public var category: ShortcutCategory {
        switch self {
        case .modeBrowser, .modeCanvas, .modeCompare, .prevImage, .nextImage, .toggleBrowserFullPreview:
            return .navigation
        case .markApproved, .markMaybe, .markRejected,
             .rate0, .rate1, .rate2, .rate3, .rate4, .rate5,
             .moveToTrash, .sendToCanvas, .compareSelected:
            return .browserReview
        case .canvasFitScene, .canvasGridArrange, .canvasNormalizeSize, .canvasRemoveSelected, .canvasQuickPeek, .toggleCanvasPureFullscreen:
            return .canvas
        case .toggleInspector, .toggleGrayscale, .toggleColorPicker, .toggleAlwaysOnTop:
            return .viewTools
        case .showHelpGuide, .newWindow, .checkForUpdates:
            return .fileWindow
        }
    }

    public var scope: ShortcutScope {
        switch self {
        case .prevImage, .nextImage, .toggleBrowserFullPreview,
             .markApproved, .markMaybe, .markRejected,
             .rate0, .rate1, .rate2, .rate3, .rate4, .rate5,
             .moveToTrash, .sendToCanvas, .compareSelected:
            return .browser
        case .canvasFitScene, .canvasGridArrange, .canvasNormalizeSize, .canvasRemoveSelected, .canvasQuickPeek, .toggleCanvasPureFullscreen:
            return .canvas
        case .modeBrowser, .modeCanvas, .modeCompare,
             .toggleInspector, .toggleGrayscale, .toggleColorPicker, .toggleAlwaysOnTop,
             .showHelpGuide, .newWindow, .checkForUpdates:
            return .global
        }
    }

    public var defaultCombo: KeyCombo {
        switch self {
        case .modeBrowser: return KeyCombo(key: "1", modifiers: [.command])
        case .modeCanvas: return KeyCombo(key: "2", modifiers: [.command])
        case .modeCompare: return KeyCombo(key: "3", modifiers: [.command])
        case .prevImage: return KeyCombo(key: "left")
        case .nextImage: return KeyCombo(key: "right")
        case .toggleBrowserFullPreview: return KeyCombo(key: "space")

        case .markApproved: return KeyCombo(key: "p")
        case .markMaybe: return KeyCombo(key: "u")
        case .markRejected: return KeyCombo(key: "x")
        case .rate0: return KeyCombo(key: "0")
        case .rate1: return KeyCombo(key: "1")
        case .rate2: return KeyCombo(key: "2")
        case .rate3: return KeyCombo(key: "3")
        case .rate4: return KeyCombo(key: "4")
        case .rate5: return KeyCombo(key: "5")
        case .moveToTrash: return KeyCombo(key: "backspace", modifiers: [.command])
        case .sendToCanvas: return KeyCombo(key: "c")
        case .compareSelected: return KeyCombo(key: "k")

        case .canvasFitScene: return KeyCombo(key: "f")
        case .canvasGridArrange: return KeyCombo(key: "g", modifiers: [.command, .shift])
        case .canvasNormalizeSize: return KeyCombo(key: "n", modifiers: [.command, .shift])
        case .canvasRemoveSelected: return KeyCombo(key: "backspace")
        case .canvasQuickPeek: return KeyCombo(key: "space")
        case .toggleCanvasPureFullscreen: return KeyCombo(key: "f", modifiers: [.command, .shift])

        case .toggleInspector: return KeyCombo(key: "i")
        case .toggleGrayscale: return KeyCombo(key: "g")
        case .toggleColorPicker: return KeyCombo(key: "e")
        case .toggleAlwaysOnTop: return KeyCombo(key: "t")

        case .showHelpGuide: return KeyCombo(key: "?")
        case .newWindow: return KeyCombo(key: "n", modifiers: [.command])
        case .checkForUpdates: return KeyCombo(key: "u", modifiers: [.command, .option])
        }
    }

    public static func actions(in category: ShortcutCategory) -> [ShortcutAction] {
        allCases.filter { $0.category == category }
    }
}

// MARK: - Key Modifier Flags

public struct KeyModifierFlags: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let command = KeyModifierFlags(rawValue: 1 << 0)
    public static let shift = KeyModifierFlags(rawValue: 1 << 1)
    public static let option = KeyModifierFlags(rawValue: 1 << 2)
    public static let control = KeyModifierFlags(rawValue: 1 << 3)

    public init(nsFlags: NSEvent.ModifierFlags) {
        let relevant = nsFlags.intersection(.deviceIndependentFlagsMask)
        var result: KeyModifierFlags = []
        if relevant.contains(.command) { result.insert(.command) }
        if relevant.contains(.shift) { result.insert(.shift) }
        if relevant.contains(.option) { result.insert(.option) }
        if relevant.contains(.control) { result.insert(.control) }
        self = result
    }

    public var nsModifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if contains(.command) { flags.insert(.command) }
        if contains(.shift) { flags.insert(.shift) }
        if contains(.option) { flags.insert(.option) }
        if contains(.control) { flags.insert(.control) }
        return flags
    }

    /// Standard macOS modifier glyph order: Control, Option, Shift, Command.
    public var displayGlyphs: String {
        var out = ""
        if contains(.control) { out += "\u{2303}" }
        if contains(.option) { out += "\u{2325}" }
        if contains(.shift) { out += "\u{21E7}" }
        if contains(.command) { out += "\u{2318}" }
        return out
    }
}

// MARK: - Key Combo

public struct KeyCombo: Codable, Equatable, Hashable, Sendable {
    public var key: String
    public var modifiers: KeyModifierFlags

    public init(key: String, modifiers: KeyModifierFlags = []) {
        self.key = Self.normalizeKey(key)
        self.modifiers = modifiers
    }

    public init?(event: NSEvent) {
        var mods = KeyModifierFlags(nsFlags: event.modifierFlags)
        let keyName: String
        switch event.keyCode {
        case 49: keyName = "space"
        case 51: keyName = "backspace"
        case 117: keyName = "delete"
        case 36, 76: keyName = "return"
        case 53: keyName = "escape"
        case 48: keyName = "tab"
        case 123: keyName = "left"
        case 124: keyName = "right"
        case 125: keyName = "down"
        case 126: keyName = "up"
        default:
            let chars = event.characters ?? ""
            let ignoring = event.charactersIgnoringModifiers ?? ""
            // Handle '?' naturally when user presses Shift+/ without Cmd/Opt/Ctrl
            if chars == "?" && !mods.contains(.command) && !mods.contains(.option) && !mods.contains(.control) {
                keyName = "?"
                mods.remove(.shift)
            } else if !ignoring.isEmpty {
                keyName = Self.normalizeKey(ignoring)
            } else if !chars.isEmpty {
                keyName = Self.normalizeKey(chars)
            } else {
                return nil
            }
        }

        guard !keyName.isEmpty else { return nil }
        self.key = keyName
        self.modifiers = mods
    }

    public var displayKeyGlyph: String {
        switch key {
        case "space": return "Space"
        case "backspace": return "\u{232B}"
        case "delete": return "\u{2326}"
        case "return": return "\u{21A9}"
        case "escape": return "\u{238B}"
        case "tab": return "\u{21E5}"
        case "left": return "\u{2190}"
        case "right": return "\u{2192}"
        case "up": return "\u{2191}"
        case "down": return "\u{2193}"
        default:
            return key.count == 1 ? key.uppercased() : key
        }
    }

    /// Formatted macOS shortcut badge string (e.g., `⌘⇧K`, `⌫`, `Space`, `?`).
    public var displayString: String {
        modifiers.displayGlyphs + displayKeyGlyph
    }

    public func matches(event: NSEvent) -> Bool {
        guard let candidate = KeyCombo(event: event) else { return false }
        return candidate == self
    }

    public static func normalizeKey(_ raw: String) -> String {
        let trimmed = raw.lowercased()
        switch trimmed {
        case " ": return "space"
        case "\u{7f}", "\u{08}": return "backspace"
        case "\r", "\n": return "return"
        case "\t": return "tab"
        case "\u{1b}": return "escape"
        default:
            return trimmed
        }
    }
}
