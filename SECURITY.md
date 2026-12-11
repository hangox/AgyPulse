**English** | [简体中文](SECURITY.zh-CN.md)

# Security Policy

## Local Privacy Commitment

**AgyPulse** is a native macOS companion designed to run locally on your machine:

- **Read-Only Access**: Reads session SQLite databases and state files under `~/.gemini/antigravity` strictly in read-only mode and never modifies host data.
- **Zero Conversation or Personal Content Uploads**: Never collects or uploads conversations, code snippets, file paths, model usage details, hardware UUIDs, MAC addresses, hostnames, usernames, or IP addresses.
- **Minimal Anonymous Install & Upgrade Telemetry (No Daily Heartbeats)**:
  - Only in official notarized release builds (where telemetry config is injected via build-time environment variables) and while the user toggle is enabled, AgyPulse asynchronously sends a single technical metadata event on **first install** (`app_installed`) and once on **version upgrade** (`app_upgraded`, with `from_version` and `to_version`). During routine launches and daily use on the same version, it makes **0 network requests and strictly sends no daily heartbeats**.
  - Only 7 purely technical fields are sent: `distinct_id` (locally generated random UUID v4), `app_id` (fixed `"agypulse"`), `app_version`, `build`, `arch` (`arm64` / `x86_64`), `os_major` (macOS major version), and `locale`. The payload explicitly sets `"$ip": null` inside `properties` to disable server-side IP recording.
  - **Disabled by default in self-compiled builds**: `AgyPulseAnalyticsHost` and `AgyPulsePostHogAPIKey` in `Resources/Info.plist` are empty placeholders, and all `#if DEBUG` builds are hard-disabled in code.
  - **Opt out or reset anytime**: Turn off **Send Anonymous Install & Version Analytics** or click **Reset Anonymous Analytics ID** in **Settings → General → Privacy & Analytics** to immediately generate a fresh random UUID v4.
- **Network Scope**:
  - When Sparkle automatic update checks are enabled, AgyPulse queries `SUFeedURL` over HTTPS for release metadata and verifies updates using Ed25519 (EdDSA) signatures.
  - When the anonymous telemetry conditions above are met, AgyPulse sends a single short-timeout HTTPS POST to the analytics service's `/capture/` endpoint on first install or version upgrade (failures are silently ignored).
  - If you explicitly configure an OpenAI-compatible HTTP endpoint in **Session Recap** settings, AgyPulse sends sanitized local summary requests to your chosen endpoint only when you actively enable that mode.
- **Local Permission Boundaries**:
  - **Accessibility** permission is used strictly to read host window geometry and composer focus bounds; it never records keystrokes.
  - **Screen Recording** permission is optional and is used only to compute the average luminance of a small local region around the droplet when automatic light/dark adaptation is enabled; no screen images are ever saved or transmitted.

---

## Reporting a Vulnerability

If you discover a potential security issue in AgyPulse (such as command injection, update signature verification flaws, permission boundary bypasses, or local file parsing vulnerabilities), please do **not** disclose exploit details in a public Issue.

Report it privately instead:

- Submit a private report through GitHub **Security Advisories (Report a vulnerability)** in this repository.
- We will acknowledge, investigate, and release a security fix as promptly as possible.
