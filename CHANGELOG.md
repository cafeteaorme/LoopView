# Changelog

All notable changes to **LooooooPictures** are documented in this file.

## [1.1.0] - 2026-12-19

### Added
- **Customizable Shortcut Engine (`ShortcutModels`, `ShortcutManager`, `ShortcutRecorderView`)**:
  - 28 customizable `ShortcutAction` bindings across 5 categories and 3 scopes (`.global`, `.browser`, `.canvas`) with click-to-record capture, scope-aware conflict detection, per-row reset, Reset All, and UserDefaults persistence.
- **Built-in User Guide & Dynamic Shortcuts Cheat Sheet (`HelpGuideView`)**:
  - 3-tab modal covering Magic Trackpad Gestures, Core Workflow, and a live Shortcuts Cheat Sheet synchronized with `ShortcutManager.shared`, accessible via toolbar `?`, Menu Bar Help, or `?` shortcut.
- **Self-Hosted GitHub Releases Auto-Updater & About (`UpdateService`, `AboutUpdateView`)**:
  - Canonical `cafeteaorme/LooooooPictures` release checks, semantic version comparator, automatic `arm64` DMG/ZIP + `.sha256` asset selection, live download progress, `CryptoKit` SHA256 verification, safe atomic swap with rollback backup & relaunch, and non-intrusive toolbar update badge.
- **Upgraded Magic Trackpad & Canvas Ergonomics (`CanvasNSView`)**:
  - 180ms cubic ease-out double-click zoom-fit ↔ restore and animated Fit Scene.
  - 220ms smart two-finger double-tap remove on canvas items (0ms context menu on empty canvas; canvas-only removal with clickable Undo toast).
  - Hover mini action pill (`1:1` zoom-fit/restore + `×` remove) and Canvas Quick Peek (`Space`) modal overlay.
- **Multi-Window Workspaces (`Cmd+N`), Session Restore & Batch Review (`SessionStore`, `SettingsStore`, `AppStore`)**:
  - Independent `AppStore` per window with `@FocusedValue` Menu Bar routing and cross-window settings sync.
  - Session persistence (last folder/archive, selected file, workspace mode, split ratio, window frame) and debounced canvas autosave draft (`autosave_board.looop`).
  - Browser `Auto-Advance` toggle, `Move All Approved (N)`, `Trash All Rejected (N)` with confirmation, and clickable Undo pill in the top-center toast.
- **High-Performance Disk Thumbnail Cache & Prefetch (`ImageLoaderService`)**:
  - SHA256-keyed ~200 MB LRU disk thumbnail cache (`~/Library/Caches/LooooooPictures/thumbs/`), cancellable full-res decoding, ±3 neighbor prefetcher, and `DispatchSourceMemoryPressure` cleanup.
- **10-Language Localization Expansion**:
  - Expanded all 10 locale dictionaries from 218 to **334 keys** (+116 new keys, 100% parity, 0 UI Emoji).
- **Packaging & Checksums**:
  - `scripts/package_app.sh` now emits `dist/LooooooPictures-1.1.0-arm64.dmg` + `dist/LooooooPictures-1.1.0-arm64.dmg.sha256`.

### Fixed
- Eliminated external `open -a` / Finder Open-With ghost window creation in multi-window `WindowGroup`.
- Prevented initial focus steal by the Browser sidebar search `TextField` on launch so single-key shortcuts work immediately.
- Resolved duplicate `⌥⌘U` Menu Bar shortcut conflict between `Check for Updates...` and `Review -> Maybe`.

## [1.0.0] - 2026-12-19

### Added
- **Core Architecture (`LooooooPicturesCore`)**: `ImageLoaderService` (EXIF, 256-bin RGB histogram, pixel sampler, grayscale), pure-Swift + `zlib` `ArchiveService` (ZIP/CBZ in-memory), `ReviewStore`, `CanvasBoardStore` (`.looop` + 80-step Undo/Redo), `ImageEditService` (non-destructive crop/rotate/flip + batch export), and 10-language `L10n`.
- **Native AppKit Canvas & Gesture Engine**: `CanvasNSView`, `CompareViewportNSView`, and `SingleImageNSView` with Magic Trackpad & mouse presets, marquee selection, layout/normalization tools, split-curtain compare, grayscale, and live eyedropper HUD.
- **Dark-Studio macOS Interface (`LooooooPictures`)**: Browser, Canvas, and Compare workspaces, collapsible Inspector, Crop & Batch Export sheets, Settings, Always-on-Top window toggle, and programmatic squircle `AppIcon.icns`.
