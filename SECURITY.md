# Security & Privacy Policy

## Local-First Privacy Guarantees

LoopView is built as a **100% local-first** desktop application:

- **Zero Telemetry & Zero Analytics**: LoopView collects no usage analytics, crash telemetry, device fingerprints, or file metadata.
- **Zero Cloud Uploads**: Your images, ZIP/CBZ archives, review ratings/tags, and `.looop` boards never leave your Mac.
- **Single Optional Network Request**: The only outbound network access LoopView ever performs is the optional GitHub Releases update check (`https://api.github.com/repos/cafeteaorme/LoopView/releases/latest`), which can be disabled anytime in **Settings -> Updates**.

## Update Integrity & Safety

- Every official release publishes an accompanying `.sha256` checksum asset (`LoopView-<version>-arm64.dmg.sha256`).
- `UpdateService` verifies the downloaded package digest via Apple `CryptoKit.SHA256` and validates `CFBundleIdentifier == com.ayanamid.loopview` before performing an atomic app swap with automatic rollback backup on failure.

## Supported Versions

Security fixes are applied to the latest `1.x` release on `main`.

## Reporting a Vulnerability

If you discover a security issue (for example in archive parsing, `.looop` decoding, or update verification), please report it responsibly via:

- **GitHub Security Advisories** (preferred for private disclosure): https://github.com/cafeteaorme/LoopView/security/advisories/new
- Or open a minimal issue without sensitive exploit details at: https://github.com/cafeteaorme/LoopView/issues

Please include macOS version, LoopView version, reproduction steps, and expected vs. actual behavior.
