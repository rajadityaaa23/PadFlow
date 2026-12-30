# Security Policy

## Supported Versions

Security fixes are provided for the latest `1.x` release only.

| Version | Supported |
| --- | --- |
| Latest `1.x` (currently `1.0.2`) | Yes |
| Earlier builds / pre-releases | No |

## Reporting a Vulnerability

Please report suspected security vulnerabilities **privately** using GitHub Security Advisories rather than opening a public issue:

1. Open the repository's **Security -> Advisories -> Report a vulnerability** page, or go directly to [Report a vulnerability](https://github.com/rajadityaaa23/PadFlow/security/advisories/new).
2. Include the PadFlow version, macOS version, steps to reproduce, and any impact details. Do not include private tokens, certificates, or personal data.

### Response Timelines

- **Acknowledgement:** within **7 days**.
- **Status update:** within **30 days**.

## Local-Only Security Model

PadFlow runs locally with **no network stack**, no telemetry, no analytics, no crash-reporting SDK, and no background updater. All touch processing happens transiently in memory and is never written to disk or logged, and media queries ignore track titles, artists, albums, and artwork.

An audit of `Sources/` and `Vendor/mediaremote-adapter/` confirms zero networking APIs in application or vendored runtime code. The only `NSWorkspace.shared.open` URL invocation in `Sources/` opens macOS System Settings (`x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`). Note that `PadFlow.app` is unsandboxed (`com.apple.security.app-sandbox = false`) because it requires `CGEventTap`, `MultitouchSupport.framework`, CoreAudio, DisplayServices/DDC, and the bundled local `mediaremote-adapter` helper to function.

## Release Signing

`v1.0.2` (and earlier `1.0.x` releases) are signed with a local self-signed certificate rather than a paid Apple Developer ID and are not notarized. Verify downloaded DMGs using the SHA-256 checksum published on the [GitHub Releases](https://github.com/rajadityaaa23/PadFlow/releases) page.
