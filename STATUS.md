# LoopView — Project Status

- **Version**: `1.9.0` (Build `11`)
- **Platform**: macOS 14+ (`arm64` Apple Silicon native)
- **Repository**: https://github.com/cafeteaorme/LoopView
- **Status**: **RELEASED / 100% VERIFIED**
- **Updated**: `2026-12-22`

## Verification Gates (v1.9.0)

| Gate | Command / Scope | Result |
|---|---|---|
| 10-Language i18n & Zero UI Emoji | `python3 scripts/check_i18n.py` (46 Swift files, 10/10 locales, 604 keys) | **PASS** (0 missing, 0 empty, 0 emoji) |
| Unit & End-to-End Core ML Tests (`XCTest`) | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` | **PASS** (48/48 tests including Display P3 + sRGB non-square Core ML LaMa inpainting, 0 failures, 3.517s) |
| Release Build & Packaging | `bash scripts/package_app.sh` | **PASS** (`arm64` release + strict ad-hoc codesign + `plutil -lint Info.plist` OK + DMG + SHA256) |
| Installed Bundle Verification | `codesign --verify --deep --strict /Applications/LoopView.app` | **PASS** (`v1.9.0` Build `11`, `LoopView_LoopViewCore.bundle` + `Locales/zh-Hans.json` verified) |
| Live Launch Health Check | `/Applications/LoopView.app` relaunched with real image asset | **PASS** (process running, 0 crash logs) |

## Shipped Artifacts (v1.9.0)

- App Icon: `dist/AppIcon.icns` (generated via `scripts/generate_icon.swift`)
- App Bundle: `dist/LoopView.app`
- Distributable DMG: `dist/LoopView-1.9.0-arm64.dmg` (4.9 MB, includes `FIRST_LAUNCH_READ_ME.txt` + `/Applications` symlink)
- SHA256 Checksum: `dist/LoopView-1.9.0-arm64.dmg.sha256` (`fbbdced901ae47d9a540271ffd7824e1f9c72945d9f27bbcafd26614b03c96c3`)
- Installed App: `/Applications/LoopView.app`
- Optional Core ML Model (local user cache, not bundled in DMG): `~/Library/Application Support/LoopView/Models/LaMa.mlpackage` (Apache-2.0, ~206 MB)
