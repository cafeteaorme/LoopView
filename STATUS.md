# LoopView — Project Status

- **Version**: `1.5.0` (Build `6`)
- **Platform**: macOS 14+ (`arm64` Apple Silicon native)
- **Repository**: https://github.com/cafeteaorme/LoopView
- **Status**: **RELEASED / 100% VERIFIED**
- **Updated**: `2026-12-19`

## Verification Gates (v1.5.0)

| Gate | Command / Scope | Result |
|---|---|---|
| 10-Language i18n & Zero UI Emoji | `python3 scripts/check_i18n.py` (39 Swift files, 10/10 locales, 396 keys) | **PASS** (0 missing, 0 empty, 0 emoji) |
| Unit Tests (`XCTest`) | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` | **PASS** (31/31 tests: 6 core + 5 v1.1 + 6 v1.2 + 4 v1.3 + 5 v1.4 + 5 v1.5, 0 failures, 1.899s) |
| Release Build & Packaging | `bash scripts/package_app.sh` | **PASS** (`arm64` release, 0 errors/warnings + strict ad-hoc codesign + `plutil -lint Info.plist` OK + DMG + SHA256) |
| Installed Bundle Verification | `codesign --verify --deep --strict /Applications/LoopView.app` | **PASS** (`v1.5.0`, `LoopView_LoopViewCore.bundle` + `Locales/zh-Hans.json` verified) |
| Live Launch Health Check | `/Applications/LoopView.app` opened mixed-aspect folder (`open -g`) | **PASS** (main window `1380x928` created cleanly, 0 crash logs) |

## Shipped Artifacts (v1.5.0)

- App Icon: `dist/AppIcon.icns` (1.5 MB, generated via `scripts/generate_icon.swift`)
- App Bundle: `dist/LoopView.app`
- Distributable DMG: `dist/LoopView-1.5.0-arm64.dmg` (4.0 MB, includes `FIRST_LAUNCH_READ_ME.txt` + `/Applications` symlink)
- SHA256 Checksum: `dist/LoopView-1.5.0-arm64.dmg.sha256` (`5cb9f190fa91adf10d15bd47a07223661bf98074e02f6d0e9fd77552451e3712`)
- Installed App: `/Applications/LoopView.app`
