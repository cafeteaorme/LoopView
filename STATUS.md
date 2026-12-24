# LoopView — Project Status

- **Version**: `2.0.0` (Build `15`)
- **Platform**: macOS 14+ (`arm64` Apple Silicon native)
- **Repository**: https://github.com/cafeteaorme/LoopView
- **Status**: **RELEASED / 100% VERIFIED**
- **Updated**: `2026-12-25`

## Verification Gates (v2.0.0)

| Gate | Command / Scope | Result |
|---|---|---|
| 10-Language i18n & Zero UI Emoji | `python3 scripts/check_i18n.py` (49 Swift files, 10/10 locales, 651 keys) | **PASS** (0 missing, 0 empty, 0 emoji) |
| Unit & End-to-End Tests (`XCTest`) | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` | **PASS** (56/56 tests including Apple Photos Spring Physics, Vision OCR, Animated GIF decoder, EXIF/GPS stripper, safe rename, real `NSWindow` tooltip geometry & Core ML Display P3 inpainting, 0 failures) |
| Zero-Warning Release Build & Packaging | `bash scripts/package_app.sh` | **PASS** (`arm64` release, **0 compiler warnings**, strict ad-hoc codesign + `plutil -lint Info.plist` OK + DMG + SHA256) |
| Installed Bundle Verification | `codesign --verify --deep --strict /Applications/LoopView.app` | **PASS** (`v2.0.0` Build `15`, `LoopView_LoopViewCore.bundle` + `Locales/zh-Hans.json` verified) |
| Live Launch Health Check | `/Applications/LoopView.app` relaunched with real image asset | **PASS** (process running, 0 crash logs) |

## Shipped Artifacts (v2.0.0)

- App Icon: `dist/AppIcon.icns` (generated via `scripts/generate_icon.swift`)
- App Bundle: `dist/LoopView.app`
- Distributable DMG: `dist/LoopView-2.0.0-arm64.dmg` (5.1 MB, includes `FIRST_LAUNCH_READ_ME.txt` + `/Applications` symlink)
- SHA256 Checksum: `dist/LoopView-2.0.0-arm64.dmg.sha256` (`ed583a6440eb81b1c5373125a8c69b436901d7bb3`)
- Installed App: `/Applications/LoopView.app`
- Optional Core ML Model (local user cache, not bundled in DMG): `~/Library/Application Support/LoopView/Models/LaMa.mlpackage` (Apache-2.0, ~206 MB)
