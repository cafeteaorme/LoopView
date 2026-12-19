# Changelog

All notable changes to **LoopView** are documented in this file.

## [1.3.0] - 2026-12-19

### Added
- **Two-Finger Hover-to-Rotate & ±3° Magnetic Snap (`CanvasNSView`, `SingleImageNSView`, `SettingsStore`)**:
  - Enabled `enableTwoFingerRotate` by default (with one-time `looop.migrated.twoFingerRotateDefault.v13` migration for existing installs while respecting subsequent manual toggle-off).
  - Rotating directly over any hovered canvas item automatically targets & selects it without pre-clicking, snaps magnetically within ±3° of `0° / 90° / 180° / 270°` (`Option` bypasses snap) with live degree HUD badge and subtle `.snap` acoustic tick, and commits a single Undo step.
  - Added temporary two-finger preview rotation with 90° magnetic snap to `SingleImageNSView` (resets on prev/next image or Fit).
- **Zero-Dependency Procedural Studio Audio Engine (`SoundEffectService`)**:
  - Synthesizes 9 warm 44.1kHz 16-bit mono PCM WAV studio cues in memory (`.canvasRemove`, `.canvasAdd`, `.canvasClear`, `.approve`, `.maybe`, `.reject`, `.undo`, `.snap`, `.trash`) with 45ms per-effect cooldown and live volume/toggle controls (`Settings -> General`: Sound Effects toggle, Volume slider, Test Sound preview).
- **120fps Non-Blocking Canvas & UI Motion System (`CanvasNSView`, `AppStore`, `UI/**`)**:
  - Smooth 220ms cubic ease-out delete lift/fade (`exitingItems`), 200ms spring-in add/undo-restore (`enteringAnimations`), 220ms arrange/pack/align/normalize/rotate-90° geometry morph (`itemMorphs`), 110ms hover mini pill fade, and subtle Browser thumbnail hover lift.
  - Added master `enableUIAnimations` toggle (`Settings -> General`) combined with macOS Reduce Motion (`store.animationsEnabled`) so all Canvas & SwiftUI transitions switch cleanly to 0ms instant updates when disabled.
- **10-Language Localization Expansion**:
  - Expanded all 10 locale dictionaries from 356 to **365 keys** (+9 v1.3.0 keys + updated hover-to-rotate/90° snap guide copy, 100% parity, 0 UI Emoji).

### Fixed
- **Rapid-Click & Concurrency Hardening**:
  - Added 4pt drag hysteresis across `CanvasNSView`, `SingleImageNSView`, and `CompareViewportNSView` so double-click finger tremor never drags items or clears `zoomRestoreState`.
  - Hardened multi-click handling (`clickCount >= 2` even/odd separation + mid-flight original viewport preservation), 140ms post-remove right-tap cooldown, and `viewportCommitGeneration` stale async viewport cancellation.
  - Fixed Browser grid false fullscreen on rapid A -> B -> C clicking via strict per-item identity + `NSEvent.doubleClickInterval` tracking and 8pt marquee hysteresis.
  - Added `containerLoadToken` task cancellation in `openFolder` / `openArchive` and 300ms rapid-click deduplication in `addMediaItemsToCanvas`.

## [1.2.0] - 2026-12-19

### Added
- 3-mode zero-overlap Browser layouts (`Justified`, `Uniform Grid`, `Masonry`) with fast header-only EXIF-aware `probePixelSize`, true Shift-range/Cmd-toggle/Marquee/`Cmd+A` multi-selection + floating batch bar, collapsible Canvas Drop Dock, Recent Opened sidebar history, Canvas `Add Folder` & undoable `Clear Canvas`, live Canvas Inspector sync, aspect-locked Crop handles, and 356-key 10-language localization.

## [1.1.0] - 2026-12-19

### Added
- Customizable 28-action Shortcut Engine (`ShortcutManager`), 3-tab User Guide & Dynamic Shortcuts Cheat Sheet (`HelpGuideView`), self-hosted `cafeteaorme/LoopView` GitHub Releases auto-updater with SHA256 verification (`UpdateService`), 180ms smooth double-click zoom-fit/restore, 220ms two-finger double-tap remove, hover mini action pill, Canvas Quick Peek, multi-window workspaces (`Cmd+N`), session persistence, disk LRU thumbnail cache (~200 MB), and 334-key 10-language localization.

## [1.0.0] - 2026-12-19

### Added
- Initial native macOS Apple Silicon studio release with Browser, Infinite Canvas (`.looop`), Compare Viewport, Inspector RGB Histogram & EXIF, pure-Swift ZIP/CBZ in-memory archive reader, non-destructive Crop & Batch Export, and 10-language live localization.
