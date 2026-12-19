# LooooooPictures — Project Status

- **Version**: `1.1.0` (Build `2`)
- **Platform**: macOS 14+ (`arm64` Apple Silicon native)
- **Repository**: `cafeteaorme/LooooooPictures`
- **Status**: **RELEASED / 100% VERIFIED**
- **Updated**: `2026-12-19`

## Verification Gates (v1.1.0)

| Gate | Command / Scope | Result |
|---|---|---|
| 10-Language i18n & Zero UI Emoji | `python3 scripts/check_i18n.py` (34 Swift files, 10/10 locales, 334 keys) | **PASS** (0 missing, 0 empty, 0 emoji) |
| Unit Tests (`XCTest`) | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` | **PASS** (11/11 tests: 6 v1.0 + 5 v1.1, 0 failures, 0.635s) |
| Release Build & Packaging | `bash scripts/package_app.sh` | **PASS** (`arm64` release + strict ad-hoc codesign + DMG + SHA256) |
| Installed Bundle Verification | `codesign --verify --deep --strict /Applications/LooooooPictures.app` | **PASS** (`v1.1.0`, `LooooooPictures_LooooooPicturesCore.bundle` + `Locales/zh-Hans.json` verified live) |
| Live Launch & Visual QA | `/Applications/LooooooPictures.app` opened folder + `.looop` board, Help Guide, Settings -> Shortcuts, About & Updates | **PASS** (0 crash logs; zero raw keys, zero garbled text, zero UI Emoji, zero clipping/overlap) |

## Shipped Artifacts (v1.1.0)

- App Icon: `dist/AppIcon.icns` (1.5 MB, generated via `scripts/generate_icon.swift`)
- App Bundle: `dist/LooooooPictures.app`
- Distributable DMG: `dist/LooooooPictures-1.1.0-arm64.dmg`
- SHA256 Checksum: `dist/LooooooPictures-1.1.0-arm64.dmg.sha256`
- Installed App: `/Applications/LooooooPictures.app`

## Visual QA Resolution Log

- **v1.1.0 — Multi-Window External Open-With (`LooooooPicturesApp.swift`)**: Fixed ghost empty window spawned on Finder/`open -a` launch via `.handlesExternalEvents` routing + launch session restore guard.
- **v1.1.0 — Search Field Initial Focus Steal (`MainWindowView.swift`)**: Cleared automatic SwiftUI initial `NSTextView` focus on launch so `?` and single-key shortcuts work immediately.
- **v1.1.0 — Menu Shortcut Disambiguation (`LooooooPicturesApp.swift`)**: Separated `Check for Updates...` (`⌥⌘U`) from `Review -> Maybe` (`⌥⌘M`).
- **v1.0.0 — Browser Split Layout (`BrowserView.swift`)**: Replaced macOS SwiftUI `VSplitView` with `GeometryReader` + draggable studio horizontal splitter.
- **v1.0.0 — Canvas Toast Overlay (`MainWindowView.swift`)**: Relocated toast pill to top-center so it never collides with bottom Canvas floating pill toolbar.
- **v1.0.0 — macOS 14+ AppKit Viewport Clipping (`CanvasNSView`, `CompareViewportNSView`, `SingleImageNSView`)**: Added explicit `clipsToBounds = true`, `layer?.masksToBounds = true`, and `ctx.clip(to: bounds)`.
