# Contributing to LoopView

Thank you for your interest in contributing to **LoopView**.

## Development Environment

- **OS**: macOS 14.0 (Sonoma) or later on Apple Silicon (`arm64`)
- **Toolchain**: Full **Xcode** installation (Swift 5.10+ with `SwiftUIMacros`; Command Line Tools alone does not ship `libSwiftUIMacros.dylib`)
- **Python**: Python 3.9+ (for running `scripts/check_i18n.py`)

If `xcode-select -p` points to Command Line Tools, prefix Swift commands with:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

## Build & Verification Checklist

Before opening a Pull Request, please run all three verification gates locally:

```bash
# 1. Verify 10-language localization parity & zero UI Emoji
python3 scripts/check_i18n.py

# 2. Run the full XCTest suite
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# 3. Verify release compilation (and optionally full .app/.dmg assembly)
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build -c release --arch arm64
```

## Coding & Design Conventions

- **Zero External Dependencies**: Prefer native macOS frameworks (`AppKit`, `SwiftUI`, `ImageIO`, `CoreGraphics`, `CryptoKit`) over adding third-party packages.
- **Zero UI Emoji**: Use Apple SF Symbols (`Image(systemName:)` / `NSImage(systemSymbolName:)`) for all UI icons. `scripts/check_i18n.py` enforces zero emoji in Swift string literals and locale JSON files.
- **10-Language Localization**: Every user-visible string must go through `L10n.shared.t("...")` and be added to all 10 dictionaries under `Sources/LoopView/Resources/Locales/` (`zh-Hans`, `zh-Hant`, `en`, `ja`, `ko`, `es`, `fr`, `de`, `pt`, `ru`) with matching format placeholders (`%d`, `%@`).
- **AppKit Viewport Clipping**: Custom `NSView` subclasses must set `clipsToBounds = true`, `layer?.masksToBounds = true`, and `ctx.clip(to: bounds)` to avoid drawing over sibling SwiftUI toolbars on macOS 14+.
- **Non-Destructive by Default**: Never silently overwrite or permanently delete user images on disk. Canvas removal only removes the reference from the board; file deletion always routes to macOS Trash (`NSWorkspace.shared.recycle`) with undo support.

## Pull Request Expectations

1. Keep PRs focused on a single feature, fix, or refactor.
2. Add or update unit tests in `Tests/LoopViewTests/` for new logic or bug fixes.
3. Update `docs/CONTRACT.md` when adding public APIs or localization keys.
4. Ensure GitHub Actions CI (`ci.yml`) is green.
