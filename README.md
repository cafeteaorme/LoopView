# LoopView

A native macOS (Apple Silicon `arm64`, macOS 14+) image browser, infinite reference canvas, and pixel-accurate comparison studio built with Swift, AppKit, and SwiftUI.

- **Repository**: https://github.com/cafeteaorme/LoopView
- **License**: GPLv3

## Key Capabilities

- **3-Mode Zero-Overlap Browser & Culling Studio**: Switch instantly between **Justified** (equal-height adaptive rows, default), **Uniform Grid** (equal-width uncropped cards), and **Masonry** (waterfall columns) backed by fast header-only `ImageIO` dimension probing, an in-memory + ~200 MB LRU disk thumbnail cache, and ±3 neighbor prefetching. Includes rapid-click-hardened 0ms selection, `Shift`-range / `Cmd`-toggle / `Cmd+A` / rubber-band marquee multi-selection with floating batch bar, direct in-memory ZIP/CBZ browsing, review status (`Approved` / `Maybe` / `Rejected`), 0–5 star ratings, 6 color tags, Auto-Advance, batch `Move All Approved` / `Trash All Rejected`, Recent Opened history, and one-click favorite-folder move with Undo toast.
- **Browser Canvas Drop Dock**: Collapsible bottom staging dock lets you drag thumbnails (or multi-selections) straight onto the Canvas without leaving Browser mode, shows live Canvas item count & mini-thumbnail strip, and offers instant `+ Add Selected`, `Clear`, and `Open Canvas ->` actions.
- **Infinite Reference Canvas (`.looop`)**: Pure AppKit `NSView` infinite canvas tuned for **Apple Magic Trackpad** ergonomics — inertial two-finger pan, cursor-anchored pinch-to-zoom, **default-ON two-finger hover-to-rotate with ±3° magnetic snap to 0°/90°/180°/270°** (`Option` bypasses snap), 180ms cubic ease-out double-click zoom-fit ↔ restore, 220ms smart two-finger double-tap remove (canvas-only with Undo toast), hover mini action pill (`1:1` / `×`), Canvas Quick Peek (`Space`), 120fps non-blocking add/remove/arrange animations, folder import (`Add Folder`), undoable `Clear Canvas`, live Inspector sync on selection, 80-step Undo/Redo, and portable `.looop` boards with debounced autosave drafts.
- **Zero-Dependency Procedural Studio Sound & Motion Feedback**: Warm 44.1kHz synthesized studio acoustic sound effects for review marks, canvas add/remove/clear, 90° angle snap, undo, and trash (with volume slider, Test Sound preview, and master toggle), plus a master UI & Canvas Animations toggle that automatically respects macOS Reduce Motion.
- **Dual Comparison Viewport, Inspector & Non-Destructive Tools**: Side-by-Side (sync zoom) and Split Curtain Slider modes, context-aware Inspector (256-bin RGB + Luminance histogram, live Eyedropper sRGB Hex/RGB, EXIF), grayscale preview, Always-on-Top floating window, aspect-locked non-destructive Crop & Save As, and JPEG/PNG/HEIC/TIFF batch export.
- **Multi-Window Workspaces, Shortcuts, Help & Self-Hosted Updater**: Independent `Cmd+N` workspaces with synced global settings, automatic session restore, 28 customizable shortcuts with conflict detection, 3-tab Help & Magic Trackpad Guide (`?`), 10-language live localization (365 keys), and `cafeteaorme/LoopView` GitHub Releases auto-updater with SHA256 verification.

## Build, Test & Package

Requires macOS 14+ on Apple Silicon and Xcode (for SwiftUI macros).

```bash
# 1. Verify 10-language i18n parity & zero UI Emoji
python3 scripts/check_i18n.py

# 2. Run full XCTest suite (21 tests covering v1.0 + v1.1 + v1.2 + v1.3)
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# 3. Build release .app, sign, package .dmg + .sha256, and install to /Applications/LoopView.app
bash scripts/package_app.sh
```

## Outputs

- App bundle: `dist/LoopView.app`
- Distributable DMG: `dist/LoopView-1.3.0-arm64.dmg`
- Release SHA256 checksum: `dist/LoopView-1.3.0-arm64.dmg.sha256`
- Installed app: `/Applications/LoopView.app`
