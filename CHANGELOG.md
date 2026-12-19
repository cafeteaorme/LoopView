# Changelog

All notable changes to **LoopView** are documented in this file.

## [1.5.0] - 2026-12-19

### Added
- **Canvas Borderless Pure Fullscreen Mode (`AppStore`, `MainWindowView`, `CanvasWorkspaceView`, `CanvasNSView`, `LoopViewApp`)**:
  - Toggle edge-to-edge pure fullscreen Canvas via `Cmd+Shift+F` (`ShortcutAction.toggleCanvasPureFullscreen`), Canvas floating pill button, or View Menu; syncs native macOS fullscreen and hides top toolbar, right Inspector, and bottom Canvas pill.
  - Added a 22pt top-edge hover zone sliding down a translucent HUD pill (item count | live `CanvasZoomBadge` | `Exit Fullscreen (Esc)`) plus `Esc` exit and `NSWindow.didExitFullScreenNotification` sync.
- **Recursive Subdirectory Scanner, Large-Folder Guard & Streaming Batches (`FolderScannerService`, `AppStore`, `MainWindowView`)**:
  - Lightweight metadata-only recursive scanning (skips hidden files and macOS `.app`/package bundles, zero pixel decoding) with Browser (`500` images / `2 GB`) and Canvas (`60` images / `500 MB`) thresholds.
  - Added `LargeFolderGuardSheet` (`pendingLargeFolderAlert`) allowing **Load All**, **Top-Level Only**, **Load First K**, or **Cancel**, plus cooperative streaming (first 60 items immediately, then 150-item batches) so massive folders open instantaneously.
- **Decoupled High-Frequency State & 4-Way Bounded Decode Pool (`LiveStateObjects`, `ImageLoaderService`)**:
  - Split `LiveHUDState` (zoom %, loading/import pills, toasts) and `InspectorLiveState` (picked color, EXIF metadata, RGB histogram) out of `AppStore.objectWillChange` so zoom/pan, eyedropper hover, and toast animations re-render only leaf HUD/Inspector views with zero full-window rebuilds.
  - Added `AsyncConcurrencyLimiter(limit: 4)` actor bounding background thumbnail decodes so large grids never starve UI clicks.
- **Canvas Interactive Fast-LOD & 200ms Cursor-Anchored Double-Click Zoom (`CanvasNSView`, `SingleImageNSView`, `CompareViewportNSView`)**:
  - Added `isInteractivelyNavigating` + 80ms settle timer in `CanvasNSView` serving cached LOD bitmaps during pan/zoom/drag and sharpening cleanly after settle.
  - Upgraded `SingleImageNSView` & `CompareViewportNSView` double-click 100%/Fit and Reset View to smooth 200ms cubic ease-out cursor-anchored log-zoom animations (gated on `store.animationsEnabled`).
- **Color Tag Filter "None" (`BrowserColorFilter`, `BrowserView`)**:
  - Added explicit `All` / `None` (untagged-only `nosign`) / 6-color filter row with full `22×22` `.contentShape(Rectangle())` hit targets.
- **10-Language Localization & READMEs**:
  - Expanded all 10 locale dictionaries from 377 to **396 keys** (+19 v1.5.0 keys, 100% parity, 0 UI Emoji) and updated all 10 Showcase READMEs.

### Fixed
- **100% Full-Area Hit Targets & Zero-Lag Mode Switching**: Fixed `StudioPressButtonStyle` to apply `.contentShape(Rectangle())` on the outer unscaled frame, audited every `.buttonStyle(.plain)` / tab / sidebar / dock / modal button across the app for full-area `.contentShape(Rectangle())`, and removed blocking root `withAnimation` on workspace tab switches.
- **True Sleep / Hide for Inactive AppKit Views**: Added `isActive` + `setActiveMode(_:)` across `CanvasNSView`, `SingleImageNSView`, and `CompareViewportNSView` (`isHidden = true`, invalidating timers & tracking areas when hidden so inactive tabs consume 0% CPU and never steal cursors/events).
- **0px Drag-to-Cursor Alignment**: Passed the current `mouseDragged` event to `SingleImageNSView.beginDraggingSession` with symmetrically centered `96×96` preview + tightened `DragThumbnailPreviewView` (`88×68`).

## [1.4.0] - 2026-12-19

### Added & Fixed
- One-click **Default macOS Image Viewer** (`DefaultViewerService`, `LSHandlerRank = Default`, expanded ImageIO/UTType support), zero system beeps (`NSBeep` eliminated across all AppKit views/key monitor/Crop `.sheet(item:)`), GPU-fast zero-blur framing, bounded 180 MB LRU Canvas cache, off-main-thread `ReviewStore`/`SessionStore`/`Cmd+S`/Canvas import I/O, `SingleImageNSView` drag source + auto-expanding `CanvasDropDockView`, `matchedGeometryEffect` sliding pills, shimmer & loading states, and `Cmd+Delete` Canvas safety fix.

## [1.3.0] - 2026-12-19

### Added
- Default-ON two-finger hover-to-rotate with ±3° 90° magnetic snap, zero-dependency procedural 44.1kHz studio audio engine (`SoundEffectService`), 120fps non-blocking Canvas animations + master `enableUIAnimations` toggle, rapid-click hardening, open-source governance kit (`LICENSE` GPLv3, `INSTALL.md`, `CONTRIBUTING.md`, `SECURITY.md`, `THIRD_PARTY_NOTICES.md`, GitHub Actions CI), and 10-language Showcase READMEs.

## [1.2.0] - 2026-12-19

### Added
- 3-mode zero-overlap Browser layouts (`Justified`, `Uniform Grid`, `Masonry`), true Shift-range/Cmd-toggle/Marquee/`Cmd+A` multi-selection + floating batch bar, collapsible Canvas Drop Dock, Recent Opened history, Canvas `Add Folder` & undoable `Clear Canvas`, live Canvas Inspector sync, and aspect-locked Crop handles.

## [1.1.0] - 2026-12-19

### Added
- Customizable Shortcut Engine (`ShortcutManager`), 3-tab User Guide & Dynamic Shortcuts Cheat Sheet (`HelpGuideView`), self-hosted `cafeteaorme/LoopView` GitHub Releases auto-updater with SHA256 verification, 180ms smooth double-click zoom-fit/restore, 220ms two-finger double-tap remove, hover mini action pill, Canvas Quick Peek, multi-window workspaces (`Cmd+N`), session persistence, and ~200 MB LRU disk thumbnail cache.

## [1.0.0] - 2026-12-19

### Added
- Initial native macOS Apple Silicon studio release with Browser, Infinite Canvas (`.looop`), Compare Viewport, Inspector RGB Histogram & EXIF, pure-Swift ZIP/CBZ in-memory archive reader, non-destructive Crop & Batch Export, and 10-language live localization.
