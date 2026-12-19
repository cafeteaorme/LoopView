# Changelog

All notable changes to **LoopView** are documented in this file.

## [1.4.0] - 2026-12-19

### Added
- **One-Click macOS Default Image Viewer (`DefaultViewerService`, `SettingsView`, `Info.plist`)**:
  - Added `Settings -> General -> Default Image Viewer` with live status pill, **Set as Default Image Viewer** (`NSWorkspace.shared.setDefaultApplication` across JPEG/PNG/WebP/HEIC/AVIF/GIF/TIFF/BMP/RAW), and **Restore System Preview** (`/System/Applications/Preview.app`).
  - Expanded `MediaItem.isSupportedImage` via `UTType.conforms(to: .image)` + `CGImageSourceCopyTypeIdentifiers()` (supporting `jp2`, `jxl`, `exr`, `tga`, `ico`, `icns`, `jfif`, `jpe`, `rw2`, `pef`, `srw`, `nrw`, `3fr`, `svg`, etc. while excluding non-image documents).
  - Upgraded `Info.plist` with `LSHandlerRank = Default`, `UTImportedTypeDeclarations` for `public.cbz`, and native Desktop/Documents/Downloads/Removable Volumes usage descriptions.
- **Apple-Grade Fluid Motion & Non-Blocking Loading States (`UI/**`, `Canvas/**`)**:
  - Added `@Namespace` `matchedGeometryEffect` sliding capsule pills across Top Toolbar Mode Switcher, Browser Layout Switcher, Settings Tabs, and Help Guide Tabs, plus spring press feedback (`0.96`) — all gated on `store.animationsEnabled`.
  - Added `StudioShimmerPlaceholder` for loading thumbnails, animated non-blocking loading spinner in `SingleImageNSView` & `CompareViewportNSView`, non-blocking `isLoadingFolder` / `isCanvasImporting` loading pills, and instant Finder target-image preview while streaming large parent folders.
- **Full Single & Multi-Image Drag-to-Canvas (`BrowserGridViews`, `SingleImageNSView`, `CanvasNSView`, `StudioTheme`)**:
  - Added `NSDraggingSource` on `SingleImageNSView` (dragging fitted preview past 4pt carries dual `loopview-media-ids` + `.fileURL` with stacked thumbnail + count badge preview) and enabled `CanvasNSView` to receive both internal drags and Finder URLs.
  - Isolated `CanvasDropDockView` with auto-expand & magnetic cyan glow on drag hover without re-rendering the thumbnail grid.
- **10-Language Localization Expansion**:
  - Expanded all 10 locale dictionaries from 365 to **377 keys** (+12 v1.4.0 keys, 100% parity, 0 UI Emoji) and updated all 10 Showcase READMEs.

### Fixed
- **Zero System Beeps (`NSBeep` Eliminated)**:
  - Consumed unhandled non-command/non-control keys in `CanvasNSView`, `SingleImageNSView`, and `CompareViewportNSView`; mapped `Esc` in Browser preview to collapse expanded view; implemented `copy(_:)` & `selectAll(_:)`.
  - Exempted only editable `NSTextView` in key monitor so clicking Inspector metadata never breaks shortcuts or beeps; consumed matched bound shortcuts unconditionally.
  - Replaced `.sheet(isPresented: $store.showCropSheet)` with `.sheet(item: $store.cropTargetItem)` so a zero-content blocking sheet can never freeze clicks or beep.
- **Zero Main-Thread Freeze & GPU-Fast Rendering**:
  - Replaced expensive per-frame CPU Gaussian `ctx.setShadow(blur:)` across all 3 AppKit views with zero-blur 2-pass studio framing; added strict dirty-checks in `syncFromStore`; stopped 120Hz `board.viewport` publish storms; added bounded 180 MB / 72-entry LRU `CanvasNSView.imageCache` + 30s negative failure cache.
  - Switched `ImageLoaderService.prefetchAround` to cooperative cancellable screen-sized (`1600px`, concurrency `<= 2`) prefetching, off-main-thread disk cache hashing, and alpha-preserving grayscale conversion.
  - Throttled `UpdateService` download progress (`>= 1%` / 10 Hz) and stopped forwarding `updateService.objectWillChange` into `AppStore`.
  - Moved `ReviewStore` JSON persistence to a 150ms debounced background serial queue with batch APIs (`setStatus/setRating/setColorTag(_:forIDs:)`), plus background `SessionStore` & `Cmd+S` board saves, cached `CanvasItem.fileSize`, hidden-Inspector skip, and detached Canvas import I/O.
  - Fixed `marqueeDragGesture` stealing thumbnail `.onDrag`, eliminated `PreferenceKey` scroll loops, quantized thumbnail decode buckets, and kept persistent `SingleImageViewRepresentable` / `BrowserView` / `CanvasWorkspaceView` instances across switches.
- **Safety & Edge Cases**:
  - Prevented `Cmd+Delete` in Canvas mode from trashing Browser files; fixed `ActiveWindowTracker` multi-window Finder open routing; fixed `BatchExportSheet` Cancel to cancel the running export `Task`; locked `CanvasNSView.rotate` targets on gesture `.began`; added `ArchiveService` mtime/size cache invalidation, encryption detection, and GB18030/CP437 filename fallback.

## [1.3.0] - 2026-12-19

### Added
- Default-ON two-finger hover-to-rotate with ±3° 90° magnetic snap, zero-dependency procedural 44.1kHz studio audio engine (`SoundEffectService`), 120fps non-blocking Canvas animations + master `enableUIAnimations` toggle, rapid-click hardening, open-source governance kit (`LICENSE` GPLv3, `INSTALL.md`, `CONTRIBUTING.md`, `SECURITY.md`, `THIRD_PARTY_NOTICES.md`, GitHub Actions CI), and 10-language Showcase READMEs.

## [1.2.0] - 2026-12-19

### Added
- 3-mode zero-overlap Browser layouts (`Justified`, `Uniform Grid`, `Masonry`), true Shift-range/Cmd-toggle/Marquee/`Cmd+A` multi-selection + floating batch bar, collapsible Canvas Drop Dock, Recent Opened history, Canvas `Add Folder` & undoable `Clear Canvas`, live Canvas Inspector sync, and aspect-locked Crop handles.

## [1.1.0] - 2026-12-19

### Added
- Customizable 28-action Shortcut Engine (`ShortcutManager`), 3-tab User Guide & Dynamic Shortcuts Cheat Sheet (`HelpGuideView`), self-hosted `cafeteaorme/LoopView` GitHub Releases auto-updater with SHA256 verification, 180ms smooth double-click zoom-fit/restore, 220ms two-finger double-tap remove, hover mini action pill, Canvas Quick Peek, multi-window workspaces (`Cmd+N`), session persistence, and ~200 MB LRU disk thumbnail cache.

## [1.0.0] - 2026-12-19

### Added
- Initial native macOS Apple Silicon studio release with Browser, Infinite Canvas (`.looop`), Compare Viewport, Inspector RGB Histogram & EXIF, pure-Swift ZIP/CBZ in-memory archive reader, non-destructive Crop & Batch Export, and 10-language live localization.
