# LoopView Engineering Pitfalls (Never Repeat!)

## 1. macOS SwiftUI Buttons & Sliders Triggering System Alert Beep (`NSBeep`)
- **Symptom**: After clicking any SwiftUI `Button` or dragging any SwiftUI `Slider` (e.g., Browser thumbnail slider, Retouch Studio 8 adjustment sliders, Brush size slider, Settings volume slider), pressing bare keys (`Space`, `←`/`→`, `[`/`]`, letters) or empty-stack `⌘Z`/`⌘⇧Z`/`⌘⌫` triggers the macOS system alert sound (`NSBeep`).
- **Root Cause**:
  1. Interacting with a SwiftUI `Slider` (`NSSlider`) or `Button` shifts `window.firstResponder` away from custom `NSView`s (`SingleImageNSView`, `CanvasNSView`, `RetouchStageNSView`) onto `NSSlider` / `NSButton` / `NSHostingView`.
  2. When a local `.keyDown` monitor (`MainWindowView.handleKeyEvent`, `RetouchStudioSheet.installWindowKeyMonitor`) returns `event` for unhandled bare keys, or a custom `NSView.keyDown` calls `super.keyDown(with: event)`, AppKit's responder chain hits `NSWindow.noResponder(for: #selector(keyDown:))` and calls `NSBeep()`.
  3. Disabled `.keyboardShortcut` menu items (`⌘⇧Z` Redo, `⌘⌫` Trash, `⌘A`) also call `NSBeep()` if not intercepted in the active window's local key monitor.
- **Permanent 4-Layer Prevention Rule (Mandatory for EVERY new window, sheet, button, slider, or AppKit canvas)**:
  1. Add `.focusable(false)` on all SwiftUI `Slider`s and toolbar/HUD `Button`s (`StudioIconButton`) so mouse interactions never steal keyboard focus.
  2. Every custom `NSView` overriding `keyDown(with:)` MUST swallow unhandled non-Command/non-Control keys (`if mods.intersection([.command, .control]).isEmpty { return }`) instead of calling `super.keyDown`.
  3. Every independent `NSWindow` created in code (e.g., `RetouchStudioWindow`) MUST subclass `NSWindow` and override `noResponder(for:)` + `keyDown(with:)` to suppress `NSBeep()`.
  4. Every window/sheet `.keyDown` local monitor (when `firstResponder` is NOT an editable `NSTextView` and NOT `KeyCaptureNSView.isCapturing`) MUST intercept `Space`, `←`/`→`, `⌘Z`/`⌘⇧Z`/`⌘⌫`/`⌘A`, and return `nil` for all remaining unhandled bare keys.

## 2. Floating `NSPanel` Tooltips Misaligning (macOS 14+ `clipsToBounds = false` + `NSHostingView`)
- **Root Cause**:
  1. Starting in macOS 14 Sonoma, `NSView.clipsToBounds` defaults to `false`! Because of this, `NSView.visibleRect` returns the **ENTIRE WINDOW RECT** instead of `self.bounds`, which breaks BOTH `NSTrackingArea(..., options: [.inVisibleRect])` (every button's hover area covers the entire window!) AND `convert(visibleRect, to: nil)` (every tooltip anchors to the window center instead of the button!).
  2. `NSHostingView` inside a borderless `NSPanel` has automatic `sizingOptions` that fight `panel.setFrame(...)`, caches stale `fittingSize` widths, leaves stale shadows unless `invalidateShadow()` is called, and `NSTrackingArea` ignores SwiftUI `.opacity(0)` + `.allowsHitTesting(false)` on hidden workspaces.
- **Permanent Rule**:
  1. **ALWAYS set `clipsToBounds = true`** on EVERY custom `NSView` that uses `visibleRect` or `NSTrackingArea(.inVisibleRect)` (`TooltipTrackingNSView`, `RetouchStageNSView`, `SingleImageNSView`, `CanvasNSView`, `CompareViewportNSView`), and ALWAYS compute `bounds.intersection(visibleRect)` when anchoring!
  2. **NEVER use per-button `NSTrackingArea` `mouseEntered`/`mouseExited` for custom SwiftUI tooltips** — moving Top→Bottom off a unified macOS titlebar, sweeping Left↔Right across adjacent buttons, or SwiftUI `.onHover` re-renders fire spurious `mouseExited` events that make tooltips flash and vanish. Instead, use passive `TooltipTrackingNSView` anchor registration + ONE global `NSEvent` pointer hit-tester with 65ms inter-button gap grace + 55ms smooth handoff + a pure AppKit `NSView` bubble (`invalidateShadow()`).

## 3. Multi-Column `HStack { LazyVStack }` Masonry Desync & Hidden Workspace Resize
- **Root Cause**: Putting multiple sibling `LazyVStack`s in an `HStack` inside a macOS `ScrollView` causes sibling columns to stop materializing cards (leaving blank column holes) after `ScrollViewReader.scrollTo` or width changes (such as removing a 284pt Inspector during Preview Mode).
- **Permanent Rule**: Keep full-window overlays (`PreviewModeView`) in an outer `ZStack` so hidden workspaces never resize; never use sibling `LazyVStack`s for Masonry (use `VStack` columns for ≤400 items and `NSClipView`-culled exact-rect `ZStack` for >400 items, with `.transaction { $0.animation = nil }`).

## 4. Zoomed-In Retouch Brush Must Stay Constant Size on Screen (Finer on Image)
- **Root Cause**: Scaling brush view diameter by `zoomMultiplier` makes the cursor giant when zoomed in, defeating the purpose of zooming for precision retouching.
- **Permanent Rule**: Keep on-screen cursor diameter constant at `brushSizePoints` and compute normalized image stroke width as `brushSizePoints / drawnImageWidth` so zooming in 4× yields a 4× finer brush on the image.
