# LooooooPictures

A native macOS (Apple Silicon `arm64`, macOS 14+) image browser, infinite reference canvas, and pixel-accurate comparison studio built with Swift, AppKit, and SwiftUI.

- **Repository**: https://github.com/cafeteaorme/LooooooPictures
- **License**: GPLv3

## Key Capabilities

- **Browser & Culling Studio**: Fast `ImageIO`/`CGImageSource` thumbnail grid backed by an in-memory + ~200 MB LRU disk thumbnail cache and ±3 neighbor prefetcher, live single-image viewer, direct in-memory ZIP/CBZ archive browsing (no temporary extraction), review status (`Approved` / `Maybe` / `Rejected`), 0–5 star ratings, 6 color tags, Auto-Advance after rating/marking, batch `Move All Approved` / `Trash All Rejected`, search/filter/sort, and one-click favorite-folder move with clickable Undo toast.
- **Infinite Reference Canvas (`.looop`)**: Pure AppKit `NSView` infinite canvas tuned for **Apple Magic Trackpad** ergonomics — inertial two-finger pan, cursor-anchored pinch-to-zoom, 180ms cubic ease-out double-click zoom-fit ↔ restore, 220ms smart two-finger double-tap remove (canvas-only with Undo toast), hover mini action pill (`1:1` / `×`), Canvas Quick Peek (`Space`), optional two-finger rotation, Finder drag & drop, marquee multi-select, grid/optimal packing, alignment, size normalization, 80-step Undo/Redo, and portable `.looop` boards with debounced autosave drafts.
- **Dual Comparison Viewport**: Side-by-Side (with synchronized zoom & pan) and Split Curtain Slider modes, quick L/R swap, zoom readout, and filmstrip slot selector.
- **Inspector & Non-Destructive Tools**: 256-bin RGB + Luminance histogram, live Eyedropper color sampler (sRGB Hex/RGB), EXIF/camera metadata, grayscale value-study preview, Always-on-Top floating window mode, non-destructive Crop & Save As, and JPEG/PNG/HEIC/TIFF batch export with max-edge resize.
- **Multi-Window Workspaces & Session Persistence**: Open independent workspaces via `Cmd+N` with synced global settings, plus automatic session restoration (last folder/archive, selected file, workspace mode, split ratio, window frame, and canvas autosave draft).
- **Customizable Shortcuts & Built-in Help Guide**: 28 customizable actions across 5 categories with click-to-record capture, live scope-aware conflict detection, and a 3-tab User Guide & dynamic Shortcuts Cheat Sheet (`?`).
- **Self-Hosted GitHub Releases Updater**: Automatic or manual check against `cafeteaorme/LooooooPictures` Releases, live download progress, `CryptoKit` SHA256 checksum verification, and safe atomic `/Applications/LooooooPictures.app` replacement with automatic rollback.
- **10-Language Live Localization**: Instant live switching without restarting across `zh-Hans`, `zh-Hant`, `en`, `ja`, `ko`, `es`, `fr`, `de`, `pt`, and `ru` (plus System auto-detect).

## Build, Test & Package

Requires macOS 14+ on Apple Silicon and Xcode (for SwiftUI macros).

```bash
# 1. Verify 10-language i18n parity & zero UI Emoji
python3 scripts/check_i18n.py

# 2. Run full XCTest suite (v1.0 + v1.1)
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# 3. Build release .app, sign, package .dmg + .sha256, and install to /Applications/LooooooPictures.app
bash scripts/package_app.sh
```

## Outputs

- App bundle: `dist/LooooooPictures.app`
- Distributable DMG: `dist/LooooooPictures-1.1.0-arm64.dmg`
- Release SHA256 checksum: `dist/LooooooPictures-1.1.0-arm64.dmg.sha256`
- Installed app: `/Applications/LooooooPictures.app`

## Default Keyboard Shortcuts (All 28 Customizable in Settings -> Shortcuts)

- `?` — Open Help & Magic Trackpad Guide
- `Cmd+1` / `Cmd+2` / `Cmd+3` — Browser / Canvas / Compare
- `Cmd+N` — New independent workspace window
- `Cmd+Opt+U` — Check for Updates
- `P` / `U` / `X` and `0`–`5` — Approve / Maybe / Reject and Star Ratings
- `C` / `K` — Send to Canvas / Compare Selected
- `I` / `G` / `E` / `T` — Inspector / Grayscale / Eyedropper / Always on Top
- `F` — Fit Scene / Fit Image
- `Space` — Expanded Preview (Browser) or Quick Peek (Canvas; hold to pan)
- `Cmd+Delete` — Safely move selected files to Trash
