# Changelog

All notable changes to **LoopView** are documented in this file.

## [2.0.0] - 2026-12-25

### Added
- **Apple Photos-Grade 120Hz Spring & Rubber-Band Physics (`AppleSpringViewportPhysics`, `SingleImageNSView`, `CompareViewportNSView`, `RetouchStageNSView`)**: Unified analytical 2nd-order damped spring physics (velocity-preserving mid-flight retargeting), elastic rubber-band pinch below 1.0x / above max zoom with spring snapback, rubber-band edge pan + post-drag inertial momentum glide, and smooth cursor-anchored spring zoom for `Cmd+`/`Cmd-`/wheel/Space across Browser preview, Quick Preview, Compare, and Retouch Studio.
- **Full Apple-Grade Preview Right-Click Context Menu (`SingleImageNSView`, `BrowserGridViews`, `AppStore`, `ImageEditService`)**: Native `NSMenu` with SF Symbols in both split preview and Quick Preview — Copy submenu (Image / File / Path / Vision Subject Cutout PNG / Vision OCR Text), Quick Convert & Privacy (one-click PNG/JPEG/HEIC/TIFF sibling copy with auto-dedupe, Convert & Save As..., Strip EXIF/GPS Metadata Copy, Export Subject PNG, Export Animation Frame), native macOS Share / AirDrop (`NSSharingServicePicker`), dynamic Open With installed apps menu, Mirror Flip H/V (`H`/`V`), Precision Loupe (`Z`), Slideshow (`S`), Rename (`F2`), Set as Desktop Wallpaper, Reveal in Finder, and Move to Trash.
- **Native Apple Neural Engine Vision AI (`VisionStudioService`)**: Zero-download `VNGenerateForegroundInstanceMaskRequest` transparent subject cutout (copy to clipboard or export `_subject.png`) and multi-language `.accurate` `VNRecognizeTextRequest` OCR text extraction (zh-Hans/zh-Hant/en/ja/ko).
- **Native Animated Image Playback Engine (`AnimatedImagePlayer`, `PreviewAnimationControlBar`)**: Full multi-frame GIF / APNG / animated WebP playback with exact per-frame durations, 0% CPU sleep when hidden, Play/Pause (`Space`), frame stepper, scrubber slider, `0.5x/1x/2x` speed selector, and one-click Export Current Frame PNG.
- **Immersive Slideshow Mode, Mirror Flip, Precision Glass Loupe & Safe Inline Rename (`PreviewModeView`, `EditAndExportSheets`)**: Auto-advancing slideshow (`2s/3s/5s/8s`, shuffle, auto-pause on arrow keys / Esc), non-destructive H/V mirror flip, 2.0x–6.0x circular glass loupe magnifier (scroll adjusts loupe zoom), and Finder-grade `RenameItemSheet` preserving extensions and migrating review metadata.
- **10-Language Localization**: Expanded all 10 locales to **651 keys** (+47 v2.0.0 keys, 100% parity, 0 UI Emoji).

### Fixed
- **Zero Compiler Warnings**: Resolved all 3 Swift 6 concurrency migration warnings in `MagicEraserEngine.swift` for a 100% warning-free build.

## [1.9.3] - 2026-12-22

### Fixed
- **Zero-Flicker Unified Pointer Hit-Test Tooltip Engine (`StudioTooltip`)**: Replaced all per-button `NSTrackingArea` `mouseEntered`/`mouseExited` listeners with passive click-through anchor registration + a single unified `NSEvent` pointer hit-tester (`StudioTooltipManager.resolveAnchor(at:in:)`), 65ms inter-button gap grace, 55ms smooth handoff, and a lightweight 100ms watchdog active only while pending/visible — completely eliminating tooltip flash-and-vanish when entering buttons Top→Bottom from the titlebar or sweeping Left↔Right across adjacent toolbar icons.

## [1.9.2] - 2026-12-22

### Fixed
- **macOS 14+ `clipsToBounds` Tooltip Tracking & Exact Button Anchoring (`StudioTooltip`, `RetouchStageNSView`)**: Set `clipsToBounds = true` and `bounds.intersection(visibleRect)` on `TooltipTrackingNSView` (and `clipsToBounds = true` on `RetouchStageNSView`), fixing the macOS 14+ AppKit default `clipsToBounds = false` behavior where `visibleRect` and `NSTrackingArea(.inVisibleRect)` expanded to the entire window frame and caused tooltips to fire for wrong buttons or anchor to the window bottom-center; added CJK text width slack and a real `NSWindow` 3-button integration test.

## [1.9.1] - 2026-12-22

### Fixed
- **Zero-Offset Pure-AppKit 200ms Tooltips (`StudioTooltip`, `MainWindowView`)**: Replaced `NSHostingView` inside the floating `NSPanel` with a synchronously-measured pure AppKit `StudioTooltipBubbleNSView` (+ `invalidateShadow()`), eliminating SwiftUI `NSHostingView` frame-fighting and stale `fittingSize` offsets; added live `visibleRect` + pointer containment checks at presentation time, `NSView`/`CALayer` visibility walks, `@Environment(\.studioTooltipsEnabled)` gating on hidden workspaces, and instant dismiss on window move/resize/close.
- **Zero macOS System Beeps (`NSBeep`) Across Buttons, Sliders, Retouch Window & Sheets (`MainWindowView`, `RetouchStudioSheet`, `RetouchStageNSView`, `BrowserView`, `SettingsView`, `EditAndExportSheets`, `StudioTheme`, `ShortcutRecorderView`)**: Eliminated responder-chain `NSBeep()` after interacting with SwiftUI buttons/sliders via a 4-layer defense: `.focusable(false)` on sliders & icon buttons, `RetouchStudioWindow` `noResponder(for:)` override, window-scoped `.keyDown`/`.keyUp` monitors (handling Space-pan, `←`/`→`, `[`/`]`, `⌘Z`/`⌘⇧Z`, `⌘⌫`, `⌘A` and swallowing unhandled bare keys across MainWindow, Retouch Studio, and child sheets without blocking `KeyCaptureNSView`).
- **Precision Zoom-Independent Eraser Brush (`RetouchStageNSView`)**: Brush diameter now stays constant on screen (`brushSizePoints`) when zooming in 200%–800% so painted strokes become proportionally finer on image pixels (`brushSizePoints / drawnImageWidth`), with 2048px sharp live mask overlay and automatic zoom/pan reset on same-resolution image navigation (`itemID`).
- **Rock-Solid Masonry & Zero-Glitch Preview Return (`MainWindowView`, `BrowserView`, `BrowserGridViews`)**: Lifted `PreviewModeView` into an outer `ZStack` above the Studio Workspace so double-click enter/return no longer removes the toolbar/284pt Inspector or resizes `BrowserGridContainerView`; replaced Masonry's desyncing sibling `LazyVStack` columns with deterministic `VStack` columns (≤400 items) and exact `NSClipView`-culled `ZStack` (>400 items) with `.transaction { $0.animation = nil }`.

## [1.9.0] - 2026-12-22

### Added & Improved
- **200ms Native Floating Studio Tooltips (`StudioTooltip.swift`)**:
  - Replaced all 74 macOS `.help()` tooltips (~1000ms system delay) with a custom non-activating `NSPanel` floating bubble (`StudioTooltipManager`, `.studioTooltip(...)`) that appears in **200ms** (60ms smooth handoff between adjacent controls), automatically parses keyboard shortcuts into crisp keycap pills, clamps safely inside screen edges (never clipped by ScrollViews or Toolbars), and dismisses immediately on click/scroll/exit.
- **Independent Resizable Retouch Studio Window (`RetouchStudioWindowController`)**:
  - Upgraded Retouch Studio from a fixed-size SwiftUI sheet to a native resizable macOS window with full resize edges, green fullscreen/maximize support, persistent window frame memory (`LoopViewRetouchStudioWindow`), and window-scoped zero-beep shortcuts (`⌘Z` / `⌘⇧Z`, `[` / `]`, `⌘+` / `⌘-`, `⌘0`, `⌘1`, `Space`, `Esc`).
- **Zoomable & Pannable Native AppKit Retouch Stage (`RetouchStageNSView`)**:
  - Built a unified native AppKit canvas supporting **25%–800% cursor-anchored zoom** (trackpad pinch, mouse wheel, `⌘+`/`⌘-`, floating zoom pill) and smooth panning (`Space+drag`, middle-drag, or two-finger scroll) across **Tone Split Curtain, Signature Drag/Resize, and Magic Eraser Brush Painting**.
- **Smart Double-Click Preview Routing (`SingleImageNSView`)**:
  - Double-clicking an image in **Browser split preview** smoothly enters **Instant Quick Preview**; double-clicking an image in **Quick Preview** expands into the **full Studio Workspace** (if currently zoomed in, double-click smoothly resets to Fit first; `Space` and toolbar buttons remain dedicated to `100% <-> Fit`).

### Fixed (Comprehensive Bug Audit)
- **Magic Eraser Display P3 Color Shift & Seam Fix (`MagicEraserEngine`)**: Fixed sRGB LaMa output being mislabeled with Display P3 color profiles (which caused visible tinted patches on wide-gamut images); output is now strictly tagged sRGB and ColorSync-matched back into the source image's exact color space.
- **Magic Eraser Aspect-Ratio Distortion & Edge Feather Performance**: Added 1:1 square edge-clamped padding for non-square / near-edge crops (eliminating aspect distortion) and replaced O(N·r²) 2D loops with local-bbox O(N) separable dilation + 2-pass feathering (~20x faster).
- **Magic Eraser Brush Flicker, Coordinate Drift & Stale Closure Fix**: Replaced the SwiftUI-overlaid `beginTransparencyLayer` brush view with an offscreen-rasterized uniform-alpha bitmap overlay inside `RetouchStageNSView`, fixing stroke flicker, right-click mask erasing, zoom alignment, and SwiftUI binding races.
- **Magic Eraser Model Readiness, Redo History & Non-Blocking Save**: Guarded `refreshStatus()` against interrupting in-flight downloads/compiles, added `ensureCompiledModelURL()`, added full-res Erase Redo stack, moved final save encoding off the main thread, and eliminated the last Swift 6 concurrency compiler warning (`0 errors, 0 warnings`).

## [1.8.1] - 2026-12-22

### Improved
- **Comprehensive Hover Tooltips Across Every Button (`StudioTheme`, `MainWindowView`, `RetouchStudioSheet`, `CanvasWorkspaceView`, `CompareWorkspaceView`, `PreviewModeView`, `InspectorPanelView`, `BrowserView`, `EditAndExportSheets`)**:
  - Extended `StudioIconButton` with dedicated `tooltip` support and added **104 descriptive, shortcut-aware tooltips** (`tip.*`) across all 10 languages (total **596 keys**, 0 UI Emoji) covering the Studio toolbar, workspace mode switcher, Retouch Studio (Tone, Signature & Core ML Magic Eraser), Canvas floating toolbar, Compare mode, Instant Lightbox Preview, Inspector panel, Browser sidebar/dock, Crop, and Batch Export dialogs.

## [1.8.0] - 2026-12-22

### Added
- **Native Apple Silicon Core ML Magic Eraser (`MagicEraserEngine`, `MagicEraserModelManager`, `RetouchStudioSheet`)**:
  - **100% Native Core ML Inpainting (Zero Python / Zero DMG Bloat)**: Integrated Big LaMa (`LaMa.mlpackage`, Apache-2.0) running natively on Apple Silicon GPU+CPU via `CoreML` (`computeUnits = .cpuAndGPU`). Achieves ~120 ms warm inference on M5 Max with a ~4.5 MB app DMG.
  - **On-Demand One-Click Model Downloader & Custom Import**: Downloads the 206 MB Core ML model package on demand to `~/Library/Application Support/LoopView/Models/` with automatic Hugging Face -> HF-Mirror fallback, per-file SHA-256 verification, live progress & cancel support, one-time `MLModel.compileModel(at:)` caching, and support for importing custom `.mlpackage` / `.mlmodelc` models (such as 1024px or anime-tuned LaMa checkpoints).
  - **Lossless Crop-and-Stitch + Feathered Blend**: Automatically crops a context-padded square window around painted strokes, runs Core ML inference, and composites only the feathered masked region back onto the full-resolution image—leaving unmasked pixels bit-identical and preserving Alpha channels.
  - **Pro Native Brush Canvas**: Added a dedicated `Tone & Signature` / `Magic Eraser` mode switcher inside Retouch Studio featuring an AppKit brush overlay (`MagicEraserCanvasNSView`) with left-drag green mask painting, right-drag instant mask trimming, live brush cursor ring, stroke Undo/Redo, multi-step full-res Erase History Undo/Restore, and both `Save Erased Copy Only...` and full `Save Copy As...` (Erase + Tone + Signature).
- **10-Language Localization, Notices & End-to-End Core ML Tests**:
  - Expanded all 10 locale dictionaries from 466 to **492 keys** (+26 v1.8.0 Magic Eraser keys, 100% parity across 44 Swift files, 0 UI Emoji) and added `LoopViewV18Tests.swift` including end-to-end Core ML inpainting verification (45/45 tests).

## [1.7.0] - 2026-12-22

### Added
- **Native Metal-Accelerated Retouch Studio (`RetouchModels`, `RetouchEngine`, `RetouchPresetStore`, `RetouchStudioSheet`)**:
  - **8-Slider Hue-Preserving Tone & Clarity Engine**: Runtime-compiled Metal compute pipeline (with deterministic CPU fallback, verified `<= 2/255` parity) implementing hue-preserving luminance tone mapping (Brightness, Highlights, Shadows, Whites, Blacks), smooth mid-gray Contrast, skin-aware Vibrance, and separable 7-tap luminance-only Unsharp Masking (Sharpness) while strictly preserving original Alpha channels.
  - **Strength Multipliers & Built-In / Custom Presets**: Switch effortlessly between `Subtle (0.6x)`, `Standard (1.0x)`, and `Vivid (1.4x)` intensity; includes 4 built-in presets (`Original`, `Illustration Polish`, `Vivid Pop`, `Soft Pastel`) plus persistent user-saved custom presets (`~/Library/Application Support/LoopView/retouch_state.json`).
  - **Interactive Split-Curtain & Hold-for-Original Preview**: Real-time Before/After split curtain directly inside Retouch Studio with live Metal GPU frame-time telemetry, `Hold for Original` comparison, and inline prev/next image navigation across the current container.
  - **Transparent PNG Signature / Watermark Overlay**: Auto-trims surrounding transparent borders, supports `Original / White / Black` tint modes, opacity and size controls, and direct canvas drag-to-position + corner handle drag-to-resize (stored in normalized coordinates so batch exports align consistently across varying image resolutions).
  - **Non-Destructive Single Save & Batch Export Handoff (`ImageEditService`, `BatchExportSheet`)**: Save individual retouched copies (`Save Copy As...`) or pass the active Retouch Studio recipe directly into `Batch Export` (`BatchExportOptions.retouchRecipe`) to apply consistent color polish and signature stamping across selected, approved, or filtered illustrations.
  - **Multi-Entry Access**: Accessible from the top Studio toolbar (`wand.and.stars`), Inspector Quick Edit panel, Browser thumbnail context menu, Instant Lightbox Preview pill, and File menu (`Cmd+Shift+R`).
- **10-Language Localization & Unit Tests**:
  - Expanded all 10 locale dictionaries from 416 to **466 keys** (+50 v1.7.0 Retouch Studio keys, 100% parity across 43 Swift files, 0 UI Emoji) and added 5 new unit tests in `LoopViewV17Tests.swift` (41/41 tests passing).

## [1.6.0] - 2026-12-20

### Added
- **Instant Lightbox Preview Mode (`PreviewModeView`, `AppStore`, `SingleImageNSView`, `MainWindowView`, `LoopViewApp`)**:
  - **Finder Aspect-Ratio-Fitted Window**: Opening an image file from Finder (or via `open`) launches directly into a full-viewport edge-to-edge Lightbox Preview Mode whose window dynamically sizes to match the image's exact aspect ratio (clamped cleanly within `42%–84%` of the visible screen with a `420×320` floor, preserving the user's saved Studio window frame).
  - **Browser Double-Click & Context Menu Entry**: Double-clicking any thumbnail in Justified / Uniform Grid / Masonry layouts, selecting `Open Lightbox Preview` from the thumbnail context menu, or clicking the toolbar `viewfinder` button opens Instant Lightbox Preview over the full window; pressing `Esc` returns immediately to the Browser Grid (or closes the window when launched from Finder).
  - **2.0s Auto-Hiding Translucent Glass HUD**: Edge-to-edge `2pt` viewport framing with top floating pill (filename, dimensions, file size, `idx / total` counter, decoupled `PreviewZoomBadge`, `Open Studio`, Info HUD `I`, Always-on-Top `T`, Grayscale `G`, Eyedropper `E`, Exit `Esc`) and bottom floating pill (Prev/Next, Fit / 100%, Rotate CCW/CW, Approve/Maybe/Reject, Send to Canvas `C`, Move to Trash `⌘⌫`, Mini Filmstrip `F`, context-aware `Esc` hint). Auto-hide pauses while hovering HUD controls, filmstrip, or info card.
  - **On-Demand Mini Filmstrip (`F`) & Floating EXIF/Histogram Card (`I`)**: Toggle a `72×54` auto-scrolling thumbnail filmstrip with review status badges, or a top-right floating EXIF + live RGB Histogram + Eyedropper color card without shifting the centered image—refreshes metadata cleanly even when the main Studio Inspector is hidden.
  - **950ms Review Flash Badge & Smooth Lightbox Animations**: Approving/rejecting/rating inside Preview Mode displays a non-blocking `PreviewReviewFlashOverlay` (decoupled via `LiveHUDState`) with optional `autoAdvanceOnReview`; Fit <-> 100% (`0` / `Space`), Reset Fit, and ±90° rotation (`[` / `]`) animate smoothly over 200ms (gated on `enableUIAnimations`), with zero `NSBeep` on preview hotkeys and full `isActive = false` sleep for hidden workspaces.
  - **One-Key Studio Expansion (`Tab`) & Preview Settings**: Press `Tab` (or click `Open Studio`) to smoothly expand a Finder-launched Preview window into the full Browser + Canvas + Inspector workspace; added Preview Mode settings (`openImageFilesInPreviewMode`, `previewAutoResizeWindowOnNavigate`) under **Settings -> Gestures & Workflow**.
- **10-Language Localization & Showcase READMEs**:
  - Expanded all 10 locale dictionaries from 396 to **416 keys** (+20 v1.6.0 Preview Mode keys, 100% parity across 40 Swift files, 0 UI Emoji) and updated all 10 Showcase READMEs.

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
