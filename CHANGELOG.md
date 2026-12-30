# Changelog

All notable changes to PadFlow will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

> **Note on updating a self-signed app:** Replacing a self-signed `PadFlow.app` bundle may invalidate your existing macOS permission grant. After updating, open **System Settings -> Privacy & Security -> Device Control and Data Access** (macOS 27.0–27.2; **Accessibility** on macOS 14–26, or **System & App Protection Override** on macOS 27.3+), toggle **PadFlow** off and back on, then relaunch.

## [Unreleased]

## [1.0.1] - 2026-12-30

### Changed

- **2.5-second typing suppression:** Extended post-keystroke edge suppression from `300 ms` to a fixed `2.5 s` after any real keyboard keypress to prevent accidental trackpad edge triggers while typing. Normal cursor movement, clicks, scrolling, and pinch remain active during the pause, and self-posted synthetic shortcuts are matched across a `2.7 s` window (`3.0 s` retention) so PadFlow actions do not suppress follow-up touches. No `keyDown` event was added to the event tap mask, so no Input Monitoring permission is required.
- **Documentation:** Documented the `2.5 s` typing suppression rule alongside palm rejection in `README.md` and updated `docs/TECHNICAL.md`.
- **DMG `INSTALL.txt` & privacy:** Future packaged DMGs now omit the personal email address from `INSTALL.txt`, linking to GitHub Issues, `SECURITY.md`, and Private Vulnerability Reporting instead.
- **Packaging:** Self-signed Apple Silicon (`arm64`) disk image (`PadFlow-1.0.1-arm64.dmg`, `2,562,879 bytes`).

### Fixed

- **Xcode 26.6 / Swift 6.3.3 build compatibility:** Decomposed nested SwiftUI view expressions in `FloatingHUDPanel.swift` so CI on `macos-26` type-checks cleanly with zero visual or behavioral changes.

### Added

- **CI/CD & repository polish:** Added macOS `arm64` `ci.yml` workflow, automated `release-tap.yml` (`SHA256SUMS.txt` + Homebrew tap sync), `SECURITY.md`, `CHANGELOG.md`, `docs/social-preview.png`, and the 60-second demo video.

## [1.0.0] - 2026-12-29

### Added

- **Left & right edge sliders:** Adjust built-in or DDC/CI external monitor brightness (left edge) and system output volume (right edge) with haptic ticks, cursor anchoring, automatic unmute when raising volume from muted, and `4x` fine control while holding `⇧⌥`.
- **Top edge action bar:** Five customizable quick-action buttons across 12 actions (**Notes**, **Screenshot**, **Mission Control**, **Play/Pause**, **Mute**, **Lock**, **Copy**, **Paste**, **Undo**, **Spotlight**, **Next**, **Previous**) with lift-to-trigger activation so accidental brushes can be canceled by sliding away before lifting.
- **Bottom media bar:** Tap left or right to seek in `5`-second steps (**Double-tap to seek** enabled by default, or single-tap mode) and swipe left or right to skip to the previous or next track via vendored `ungive/mediaremote-adapter`.
- **Floating HUD modes & menu bar feedback:** **Full** (live trackpad map), **Minimal** (compact edge pills), and **Hidden** floating HUD modes using native Liquid Glass on macOS 26+ (with `NSVisualEffectView` fallback targeting macOS 14+), plus temporary 3-second active menu bar icon feedback.
- **Palm & typing filtering:** Configurable palm contact threshold with calibration controls, `300 ms` typing suppression after real keystrokes, instant multi-finger passthrough for native macOS gestures, and top/bottom corner precedence.
- **Customization & lifecycle:** Customizable edge sizes, Launch at Login (`SMAppService`), built-in and external Magic Trackpad support, automatic sleep/reconnect recovery, and privacy-preserving categorical `os_log` diagnostics (`subsystem == "local.padflow"`).
- **Packaging:** Self-signed Apple Silicon (`arm64`) disk image (`PadFlow-1.0.0-arm64.dmg`) containing `PadFlow.app`, `Applications` symlink, `INSTALL.txt`, `LICENSE` (MIT), and `THIRD_PARTY_NOTICES.md` (BSD-3-Clause).

[Unreleased]: https://github.com/rajadityaaa23/PadFlow/compare/v1.0.1...HEAD
[1.0.1]: https://github.com/rajadityaaa23/PadFlow/releases/tag/v1.0.1
[1.0.0]: https://github.com/rajadityaaa23/PadFlow/releases/tag/v1.0.0
