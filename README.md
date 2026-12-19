<p align="center">
  <img src="docs/assets/hero-banner.png" alt="LoopView — Native macOS Image Studio" width="100%">
</p>

<h1 align="center">LoopView</h1>

<p align="center">
  <strong>Native macOS Apple Silicon Image Browser, Trackpad-First Infinite Reference Canvas &amp; Studio Reviewer</strong>
</p>

<p align="center">
  <a href="https://github.com/cafeteaorme/LoopView/releases/latest"><img src="https://img.shields.io/badge/Version-v1.6.0-0A84FF?style=flat-square" alt="Version v1.6.0"></a>
  <img src="https://img.shields.io/badge/Platform-macOS%2014%2B%20(Apple%20Silicon)-1C1C1E?style=flat-square" alt="macOS 14+ Apple Silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPLv3-30D158?style=flat-square" alt="License GPLv3"></a>
  <img src="https://img.shields.io/badge/Languages-10%20Live-BF5AF2?style=flat-square" alt="10 Languages">
  <a href="https://github.com/cafeteaorme/LoopView/actions/workflows/ci.yml"><img src="https://github.com/cafeteaorme/LoopView/actions/workflows/ci.yml/badge.svg" alt="CI Status"></a>
</p>

<p align="center">
  <strong>English</strong> ·
  <a href="docs/i18n/README.zh-Hans.md">简体中文</a> ·
  <a href="docs/i18n/README.zh-Hant.md">繁體中文</a> ·
  <a href="docs/i18n/README.ja.md">日本語</a> ·
  <a href="docs/i18n/README.ko.md">한국어</a> ·
  <a href="docs/i18n/README.es.md">Español</a> ·
  <a href="docs/i18n/README.fr.md">Français</a> ·
  <a href="docs/i18n/README.de.md">Deutsch</a> ·
  <a href="docs/i18n/README.pt.md">Português</a> ·
  <a href="docs/i18n/README.ru.md">Русский</a>
</p>

---

**LoopView** is a fast, zero-dependency native macOS application crafted in Swift, AppKit, and SwiftUI for illustrators, photographers, concept artists, and designers. It unites a high-speed image browser and culling studio, a Magic Trackpad-native infinite reference board (`.looop`), and a pixel-accurate comparison suite—running 100% locally with zero telemetry and zero third-party packages.

## Visual Feature Showcase

### 1. Browser Mode, 3-Mode Layouts & Canvas Drop Dock

<p align="center">
  <img src="docs/assets/screenshot-browser.png" alt="LoopView Browser Mode with Multi-Selection and Canvas Drop Dock" width="100%">
</p>

- **Zero-Overlap 3-Mode Layouts**: Switch seamlessly between **Justified** (equal-height adaptive rows), **Uniform Grid** (uncropped centered cards), and **Masonry** (equal-width waterfall columns)—powered by instant header-only aspect probing (`CGImageSource`) and an LRU disk thumbnail cache.
- **True Multi-Selection & Batch Culling**: Click with zero delay, drag a rubber-band marquee, use `Shift`-range, `Cmd`-toggle, or `Cmd+A` Select All, then act from the floating multi-selection batch bar (`Send to Canvas`, `Compare`, `Approve / Maybe / Reject`, `Move to Trash`) or one-click Favorite Folders with Undo.
- **Collapsible Canvas Drop Dock & Zero-Unpack ZIP/CBZ**: Drag thumbnails directly into the bottom Canvas Drop Dock (or onto the top **Canvas** tab) without leaving your browser flow; open `.zip` and `.cbz` comic archives straight from memory alongside the live RGB Histogram and EXIF Inspector.

---

### 2. Trackpad-First Infinite Reference Canvas

<p align="center">
  <img src="docs/assets/screenshot-canvas.png" alt="LoopView Infinite Reference Canvas with Live Inspector Sync" width="100%">
</p>

- **Built for Apple Magic Trackpad**: Pure AppKit `NSView` viewport delivering silky inertial two-finger pan, cursor-anchored pinch zoom, **hover-to-rotate** with magnetic `±3°` snapping at `0° / 90° / 180° / 270°` (hold `Option` to bypass), and smooth 180ms single-finger double-click zoom-fit ↔ restore.
- **Effortless Staging & Non-Blocking Motion**: Two-finger double-tap on any canvas image removes it from the board (220ms smart disambiguation, never deletes disk files, one-click Undo) with a 120fps scale-out animation; hover any item for the translucent `1:1` / `×` mini pill, or tap `Space` for full-resolution **Quick Peek**.
- **Portable `.looop` Boards, Pure Fullscreen (`⌘⇧F`) & Live Inspector Sync**: Arrange in Grid, Pack Optimal, Normalize Width/Height/Size, save/open `.looop` boards, toggle borderless **Pure Fullscreen Canvas** (`⌘⇧F`) with top-edge hover HUD, toggle **Always on Top** (`T`), sample exact HEX/RGB with **Eyedropper** (`E`), and watch the right Inspector live-sync Histogram, EXIF, and Review metadata to your selected Canvas item.

---

### 3. Magic Trackpad Guide & 29 Customizable Shortcuts

<p align="center">
  <img src="docs/assets/screenshot-help.png" alt="LoopView Built-In Help and Magic Trackpad Guide" width="100%">
</p>

- **Always One Key Away (`?`)**: Open the built-in **Help & Trackpad Guide** anytime from the toolbar, Menu Bar, or `?` shortcut to review gestures, studio workflows, and a live cheat sheet reflecting your current key bindings.
- **29 Rebindable Actions**: Customize every Navigation, Browser/Review, Canvas (including Pure Fullscreen `⌘⇧F`), View/Tool, and File/Window shortcut in Settings using the native key recorder—complete with real-time conflict detection, single-row reset, and Reset All.

---

### 4. Studio Sound Effects, 120fps Animations & 10 Live Languages

<p align="center">
  <img src="docs/assets/screenshot-settings.png" alt="LoopView Settings showing Studio Sound Effects, Animations, and Live Language Switching" width="100%">
</p>

- **Zero-Dependency Procedural Studio Audio**: Subtle, warm 44.1kHz acoustic cues synthesized in memory for approvals, canvas actions, 90° angle snaps, and undo—with master toggle, volume slider, and instant preview button.
- **Master Animation Control & 10 Live Languages**: Toggle 120fps UI and Canvas animations anytime (with `matchedGeometryEffect` sliding pills and automatic macOS *Reduce Motion* support), switch among all **10 languages** instantly without restarting, set LoopView as your **Default macOS Image Viewer** in one click (with instant Apple Preview restore), and check for SHA-256 verified updates directly from GitHub Releases.

---

## Compare Mode & Core Capabilities

- **Side-by-Side & Split Curtain Compare (`K`)**: Inspect fine differences between two images with synchronized zoom/pan or a draggable vertical split curtain, instant L/R swap, grayscale toggle (`G`), and bottom filmstrip slot assignment.
- **Non-Destructive Quick Edit & Batch Export**: Aspect-locked visual Crop & Save As (`Free`, `1:1`, `4:3`, `16:9`—never overwrites originals), instant 90° rotate/flip copies, and multi-format Batch Export (`JPEG`, `PNG`, `HEIC`, `TIFF`) with quality and max long-edge resize.
- **Instant Lightbox Preview Mode & Default Viewer**: Double-clicking any image in Finder opens an aspect-ratio-fitted lightbox window with zero sidebar chrome—and double-clicking any thumbnail in the Browser grid expands straight into full-viewport Lightbox Preview with auto-hiding HUD controls, optional bottom filmstrip, floating EXIF/histogram card (`I`), full trackpad zoom/pan/rotate, rapid review flash, Send to Canvas (`C`), and one-key expansion into the full workspace (`Tab`).
- **Decoupled Zero-Lag Engine & Recursive Folder Guard**: Decoupled high-frequency HUD/Inspector state, sleeping hidden AppKit viewports, 4-way bounded thumbnail decoding, recursive subfolder scanning with streaming batches & Large-Folder Guard, explicit **No Color Tag** filtering, and instant opening across JPEG, PNG, WebP, HEIC, AVIF, GIF, TIFF, BMP, and RAW.
- **Multi-Window Workspaces (`Cmd+N`) & Session Restore**: Open independent windows side by side, restore your last folder, workspace mode, split ratio, and autosaved canvas draft automatically on launch.

## Installation & First Launch (macOS Gatekeeper)

1. Download the latest `LoopView-<version>-arm64.dmg` (and optional `.sha256` checksum) from [GitHub Releases](https://github.com/cafeteaorme/LoopView/releases/latest).
2. Open the DMG and drag **LoopView.app** into **Applications**.
3. Because LoopView is open-source and distributed with free ad-hoc signing (not Apple notarized), macOS Gatekeeper may show a warning on first launch on another Mac. Run once in Terminal:

```bash
xattr -cr /Applications/LoopView.app
```

Alternatively, open **System Settings -> Privacy & Security** and click **Open Anyway**. See [INSTALL.md](INSTALL.md) for SHA-256 checksum verification and full instructions.

## Build from Source

**Requirements**: macOS 14.0+ (Apple Silicon `arm64`) and Xcode 15.4+ (Swift 5.10+).

```bash
git clone https://github.com/cafeteaorme/LoopView.git
cd LoopView

# Verify 10-language localization parity & zero UI Emoji
python3 scripts/check_i18n.py

# Run all 21 XCTests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# Build release .app, .dmg, .sha256, and install to /Applications/LoopView.app
bash scripts/package_app.sh
```

## Local-First Privacy

LoopView runs 100% locally on your Mac with zero analytics, zero telemetry, zero accounts, and zero third-party SDKs. The only optional network request is checking public GitHub Releases (`api.github.com/repos/cafeteaorme/LoopView/releases/latest`), which can be disabled in **Settings -> Updates**. See [SECURITY.md](SECURITY.md) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for details.

## Contributing & License

Contributions, bug reports, and localization improvements are welcome—please read [CONTRIBUTING.md](CONTRIBUTING.md) and [CHANGELOG.md](CHANGELOG.md).

LoopView is licensed under the **GNU General Public License v3.0 (GPLv3)**. See [LICENSE](LICENSE) for full terms.
