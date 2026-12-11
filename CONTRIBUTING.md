**English** | [简体中文](CONTRIBUTING.zh-CN.md)

# Contributing to AgyPulse

Contributions, bug reports, and pull requests are welcome!

## 1. One-Click Sanitized Diagnostic Capture

If quota numbers, reset countdowns, or window tracking disagree with the official Antigravity client:

1. Click **AgyPulse → Copy AI Diagnostic (PR)** from the menu bar, or open **Settings → Permissions & Data → Diagnostics, AI Fix & Pull Request**.
2. AgyPulse reads allowlisted fields only and automatically strips:
   - Local authentication credentials such as `csrfToken`
   - Account email addresses, usernames, and User IDs
   - Chat conversation content and local absolute paths under `/Users/<username>`
3. **If you use an AI coding assistant** (Antigravity / Claude Code / Codex): click **Copy AI Fix/PR Prompt** or **Open in Antigravity** and paste it in. The assistant will compare `summaryBuckets`, `userStatusModelQuotas`, and `cachedQuotas` to pinpoint the cause.
4. **If you prefer not to use AI**: describe what you observed right inside Settings and click **Open GitHub Issue** or **Open GitHub PR…** (AgyPulse automatically copies a report template containing the sanitized snapshot and opens the corresponding GitHub page).

## 2. Local Development and Quality Gates

```bash
swiftlint --strict --quiet
swift test
```

Before opening a PR, please make sure:
- Minimal reproduction or regression tests are added under `Tests/AgyPulseCoreTests/` or `Tests/AgyPulseAppTests/`;
- Both `swiftlint` and `swift test` pass with 0 errors;
- Your diff contains no personal email addresses, internal IP addresses, secret tokens, local absolute paths, or undisclosed internal model codenames.
