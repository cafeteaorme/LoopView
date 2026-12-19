# LoopView — Project Status

- **Version**: `1.4.0` (Build `5`)
- **Platform**: macOS 14+ (`arm64` Apple Silicon native)
- **Repository**: https://github.com/cafeteaorme/LoopView
- **Status**: **RELEASED / 100% VERIFIED**
- **Updated**: `2026-12-19`

## Verification Gates (v1.4.0)

| Gate | Command / Scope | Result |
|---|---|---|
| 10-Language i18n & Zero UI Emoji | `python3 scripts/check_i18n.py` (37 Swift files, 10/10 locales, 377 keys) | **PASS** (0 missing, 0 empty, 0 emoji) |
| Unit Tests (`XCTest`) | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` | **PASS** (26/26 tests: 6 core + 5 v1.1 + 6 v1.2 + 4 v1.3 + 5 v1.4, 0 failures, 2.897s) |
| Release Build & Packaging | `bash scripts/package_app.sh` | **PASS** (`arm64` release, 0 errors/warnings + strict ad-hoc codesign + `plutil -lint Info.plist` OK + DMG + SHA256) |
| Installed Bundle Verification | `codesign --verify --deep --strict /Applications/LoopView.app` | **PASS** (`v1.4.0`, `LoopView_LoopViewCore.bundle` + `Locales/zh-Hans.json` verified) |
| Live Launch Health Check | `/Applications/LoopView.app` opened mixed-aspect folder | **PASS** (main window `1380x928` created cleanly, 0 crash logs) |

## Shipped Artifacts (v1.4.0)

- App Icon: `dist/AppIcon.icns` (1.5 MB, generated via `scripts/generate_icon.swift`)
- App Bundle: `dist/LoopView.app`
- Distributable DMG: `dist/LoopView-1.4.0-arm64.dmg` (3.9 MB, includes `FIRST_LAUNCH_READ_ME.txt` + `/Applications` symlink)
- SHA256 Checksum: `dist/LoopView-1.4.0-arm64.dmg.sha256` (`3becaa4faa7ab2934ea338bff87b76c8a5462136534a8918564f883798f76ed4`)
- Installed App: `/Applications/LoopView.app`
