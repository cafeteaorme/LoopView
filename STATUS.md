# LoopView — Project Status

- **Version**: `1.9.3` (Build `14`)
- **Platform**: macOS 14+ (`arm64` Apple Silicon native)
- **Repository**: https://github.com/cafeteaorme/LoopView
- **Status**: **RELEASED / 100% VERIFIED**
- **Updated**: `2026-12-22`

## Verification Gates (v1.9.3)

| Gate | Command / Scope | Result |
|---|---|---|
| 10-Language i18n & Zero UI Emoji | `python3 scripts/check_i18n.py` (46 Swift files, 10/10 locales, 604 keys) | **PASS** (0 missing, 0 empty, 0 emoji) |
| Unit & End-to-End Core ML Tests (`XCTest`) | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` | **PASS** (51/51 tests including real `NSWindow` unified pointer hit-test tooltip engine, Display P3 + sRGB Core ML inpainting, and zoom-independent precision brush, 0 failures, 3.651s) |
| Release Build & Packaging | `bash scripts/package_app.sh` | **PASS** (`arm64` release + strict ad-hoc codesign + `plutil -lint Info.plist` OK + DMG + SHA256) |
| Installed Bundle Verification | `codesign --verify --deep --strict /Applications/LoopView.app` | **PASS** (`v1.9.3` Build `14`, `LoopView_LoopViewCore.bundle` + `Locales/zh-Hans.json` verified) |
| Live Launch Health Check | `/Applications/LoopView.app` relaunched with real image asset | **PASS** (process running, 0 crash logs) |

## Shipped Artifacts (v1.9.3)

- App Icon: `dist/AppIcon.icns` (generated via `scripts/generate_icon.swift`)
- App Bundle: `dist/LoopView.app`
- Distributable DMG: `dist/LoopView-1.9.3-arm64.dmg` (4.9 MB, includes `FIRST_LAUNCH_READ_ME.txt` + `/Applications` symlink)
- SHA256 Checksum: `dist/LoopView-1.9.3-arm64.dmg.sha256` (`0d03350effbcbfefcee2c677cb433b3993834ff446b66f6214539ac0538d4737`)
- Installed App: `/Applications/LoopView.app`
- Optional Core ML Model (local user cache, not bundled in DMG): `~/Library/Application Support/LoopView/Models/LaMa.mlpackage` (Apache-2.0, ~206 MB)
