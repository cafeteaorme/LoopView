# Third-Party Notices

**LoopView** is designed with a **zero external SwiftPM dependency** architecture.

## Runtime & Build Dependencies

LoopView compiles and runs exclusively against native Apple macOS SDK frameworks and standard system libraries shipped with macOS 14+:

- **Apple macOS System Frameworks**: `AppKit`, `SwiftUI`, `Foundation`, `Combine`, `CoreGraphics`, `CoreML`, `CoreVideo`, `Metal`, `ImageIO`, `UniformTypeIdentifiers`, `CryptoKit` (proprietary system SDK provided by Apple Inc. as part of macOS).
- **System `libz` (`zlib`)**: Linked dynamically via the macOS system library (`/usr/lib/libz.1.dylib`) for pure-Swift in-memory ZIP/CBZ archive decompression (zlib License, Jean-loup Gailly and Mark Adler).
- **SF Symbols**: Vector UI iconography provided by Apple's macOS system SF Symbols font.
- **Procedural Studio Audio**: All 9 UI sound cues are synthesized in memory at runtime by `SoundEffectService.swift` using pure Swift math; no third-party audio samples or libraries are bundled.

## Optional On-Demand AI Models (Not Bundled in App/DMG)

- **LaMa (Resolution-robust Large Mask Inpainting with Fourier Convolutions)** — Roman Suvorov et al. (`advimman/lama`, **Apache License 2.0**), Core ML conversion via Daisuke Majima (`mlboydaisuke/LaMa-CoreML`) / `gumka/lama-coreml` (**Apache License 2.0**). Downloaded optionally by the user inside Retouch Studio to `~/Library/Application Support/LoopView/Models/` with SHA-256 verification.

## License

LoopView itself is licensed under the **GNU General Public License v3.0 (GPLv3)**. See [LICENSE](LICENSE) for the full license text.
