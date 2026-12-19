# Changelog

All notable changes to **LoopView** are documented in this file.

## [1.2.0] - 2026-12-19

### Added
- **3-Mode Zero-Overlap Thumbnail Layouts (`BrowserLayoutMode`, `BrowserGridViews`)**:
  - **Justified** (default — equal-height adaptive rows preserving exact natural aspect ratios), **Uniform Grid** (equal-width uncropped `.fit` cards), and **Masonry** (waterfall columns) backed by fast header-only `ImageLoaderService.probePixelSize(for:)` (EXIF orientation-aware, zero pixel decode).
- **True Multi-Selection & Floating Batch Bar (`BrowserSelectionMode`, `BrowserView`, `LoopViewApp`)**:
  - Zero-delay single-click selection (`replace`, `Cmd`-toggle, `Shift`-range from `selectionAnchorID`), rubber-band Marquee drag selection, `Cmd+A` Select All (Browser & Canvas), hidden-selection pruning on filter change, and floating Multi-Selection Batch Bar (`N Selected`, Send to Canvas, Compare, Review, Trash, Clear).
- **Browser Collapsible Canvas Drop Dock & Drag-to-Canvas (`BrowserView`, `MainWindowView`)**:
  - Bottom collapsible Canvas staging dock with live count badge, mini-thumbnail strip, glowing drop target (accepting dragged thumbnails & Finder URLs without leaving Browser), `+ Add Selected`, `Clear`, and `Open Canvas ->`, plus direct drop target on the top `Canvas` mode tab.
- **Recent Opened History & Canvas Utilities (`AppStore`, `BrowserView`, `CanvasNSView`, `CanvasWorkspaceView`)**:
  - Sidebar `Recent Opened` section tracking up to 8 MRU folders/archives (`recentContainerPaths`) and `.looop` boards (`recentBoardPaths`) with 1-click reopen & right-click remove.
  - Canvas `Add Folder` import (`promptAddFolderToCanvas`) and undoable `Clear Canvas` (`clearCanvas()`) with clickable Undo toast.
- **10-Language Localization Expansion**:
  - Expanded all 10 locale dictionaries from 334 to **356 keys** (+22 v1.2.0 keys, 100% parity, 0 UI Emoji).

### Fixed
- **Thumbnail Overlap**: Refactored `AsyncThumbnailImage` with strict bounds clipping (`Color.clear.overlay(...).clipped()`) so mixed wide/tall aspect ratios never bleed across cells.
- **Open Folder in Canvas Mode**: Selecting a folder via `Open Folder` while in Canvas mode now imports its images directly onto the Canvas with auto-fit & toast feedback; opening a folder in Browser/Compare switches cleanly to Browser.
- **Inspector Live Sync in Canvas Mode**: Switched Inspector & Crop sheet to `store.inspectedMediaItem` so clicking any Canvas item live-updates RGB Histogram, File Info, EXIF, and Review actions.
- **Compare Mode Stale Slots**: Opening a different folder or archive now cleanly resets `compareLeftItem` / `compareRightItem` and viewport pan/zoom.
- **Crop Sheet Aspect Lock**: Corner handles in `CropAndSaveSheet` now strictly preserve `1:1`, `4:3`, and `16:9` aspect ratios during drag.
- **Cursor Stack Safety**: Replaced `NSCursor.push()/pop()` in Browser splitter with safe `.set()` + `.onDisappear` / `mouseExited` resets.

## [1.1.0] - 2026-12-19

### Added
- Customizable 28-action Shortcut Engine (`ShortcutManager`), 3-tab User Guide & Dynamic Shortcuts Cheat Sheet (`HelpGuideView`), self-hosted `cafeteaorme/LoopView` GitHub Releases auto-updater with SHA256 verification (`UpdateService`), 180ms smooth double-click zoom-fit/restore, 220ms two-finger double-tap remove, hover mini action pill, Canvas Quick Peek, multi-window workspaces (`Cmd+N`), session persistence, disk LRU thumbnail cache (~200 MB), and 334-key 10-language localization.

## [1.0.0] - 2026-12-19

### Added
- Initial native macOS Apple Silicon studio release with Browser, Infinite Canvas (`.looop`), Compare Viewport, Inspector RGB Histogram & EXIF, pure-Swift ZIP/CBZ in-memory archive reader, non-destructive Crop & Batch Export, and 10-language live localization.
