# LoopView — Project Status

- **Version**: `1.8.1` (Build `10`)
- **Platform**: macOS 14+ (`arm64` Apple Silicon native)
- **Repository**: https://github.com/cafeteaorme/LoopView
- **Status**: **RELEASED / 100% VERIFIED**
- **Updated**: `2026-12-22`

## Verification Gates (v1.8.1)

| Gate | Command / Scope | Result |
|---|---|---|
| 10-Language i18n & Zero UI Emoji | `python3 scripts/check_i18n.py` (44 Swift files, 10/10 locales, 596 keys) | **PASS** (0 missing, 0 empty, 0 emoji) |
| Unit & End-to-End Core ML Tests (`XCTest`) | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` | **PASS** (45/45 tests including real Core ML LaMa inpainting, 0 failures, 6.366s) |
| Release Build & Packaging | `bash scripts/package_app.sh` | **PASS** (`arm64` release + strict ad-hoc codesign + `plutil -lint Info.plist` OK + DMG + SHA256) |
| Installed Bundle Verification | `codesign --verify --deep --strict /Applications/LoopView.app` | **PASS** (`v1.8.1` Build `10`, `LoopView_LoopViewCore.bundle` + `Locales/zh-Hans.json` verified) |
| Live Launch Health Check | `/Applications/LoopView.app` relaunched with real image asset | **PASS** (process running, 0 crash logs) |

## Shipped Artifacts (v1.8.1)

- App Icon: `dist/AppIcon.icns` (generated via `scripts/generate_icon.swift`)
- App Bundle: `dist/LoopView.app`
- Distributable DMG: `dist/LoopView-1.8.1-arm64.dmg` (4.8 MB, includes `FIRST_LAUNCH_READ_ME.txt` + `/Applications` symlink)
- SHA256 Checksum: `dist/LoopView-1.8.1-arm64.dmg.sha256` (`216236e278e40c44834fce276ddb959d18e53674a0082bdf4789be1c97f6b98e`)
- Installed App: `/Applications/LoopView.app`
- Optional Core ML Model (local user cache, not bundled in DMG): `~/Library/Application Support/LoopView/Models/LaMa.mlpackage` (Apache-2.0, ~206 MB)
