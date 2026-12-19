# LoopView — Project Status

- **Version**: `1.6.0` (Build `7`)
- **Platform**: macOS 14+ (`arm64` Apple Silicon native)
- **Repository**: https://github.com/cafeteaorme/LoopView
- **Status**: **RELEASED / 100% VERIFIED**
- **Updated**: `2026-12-20`

## Verification Gates (v1.6.0)

| Gate | Command / Scope | Result |
|---|---|---|
| 10-Language i18n & Zero UI Emoji | `python3 scripts/check_i18n.py` (40 Swift files, 10/10 locales, 416 keys) | **PASS** (0 missing, 0 empty, 0 emoji) |
| 10-Language README Link Integrity | Automated relative link check (`README.md` + 9 `docs/i18n/README.*.md`) | **PASS** (10/10 files, 0 broken links) |
| Unit Tests (`XCTest`) | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` | **PASS** (36/36 tests: 6 core + 5 v1.1 + 6 v1.2 + 4 v1.3 + 5 v1.4 + 5 v1.5 + 5 v1.6, 0 failures, 1.971s) |
| Release Build & Packaging | `bash scripts/package_app.sh` | **PASS** (`arm64` release, 0 errors/warnings + strict ad-hoc codesign + `plutil -lint Info.plist` OK + DMG + SHA256) |
| Installed Bundle Verification | `codesign --verify --deep --strict /Applications/LoopView.app` | **PASS** (`v1.6.0` Build `7`, `LoopView_LoopViewCore.bundle` + `Locales/zh-Hans.json` verified) |
| Live Launch Health Check | `/Applications/LoopView.app` opened 16:9 image via `open -g` (Finder Preview Mode) | **PASS** (aspect-fitted `1451×816` window = exact 16:9 ratio, 0 crash logs) |

## Shipped Artifacts (v1.6.0)

- App Icon: `dist/AppIcon.icns` (1.5 MB, generated via `scripts/generate_icon.swift`)
- App Bundle: `dist/LoopView.app`
- Distributable DMG: `dist/LoopView-1.6.0-arm64.dmg` (4.2 MB, includes `FIRST_LAUNCH_READ_ME.txt` + `/Applications` symlink)
- SHA256 Checksum: `dist/LoopView-1.6.0-arm64.dmg.sha256` (`2833f254974d9583a4afca520e2afcc0540f47f670533e8551c99d96e93b76de`)
- Installed App: `/Applications/LoopView.app`
