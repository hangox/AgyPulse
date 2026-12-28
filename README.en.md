[简体中文](README.md) | **English**

# AgyPulse

> A native macOS Liquid Glass companion for **Antigravity 2.0** and **Codex (ChatGPT Desktop)** — live token speed, cache, and quota visibility, unlimited-size path drag-and-drop, and desktop pets that keep you company while you code.

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Platform: macOS 14+](https://img.shields.io/badge/macOS-14.0%2B%20(Liquid%20Glass%20on%2026%2F27)-0B7AF0.svg)](#requirements)
[![Swift 6](https://img.shields.io/badge/Swift-6.0%2B-F05138.svg)](#build-from-source)

**AgyPulse** is a **zero-modification, out-of-process macOS 14+ companion** built for **Antigravity 2.0** and **Codex (ChatGPT Desktop)** (with native Liquid Glass on macOS 26 / 27). It never patches client files or injects into process memory, so host updates won't break it. Instead, it attaches quietly to host windows as lightweight overlays that automatically adapt to each window's light or dark appearance:

- **Window Corner Pets**: 8 official desktop companions perched along your window edges, automatically dodging your cursor and screen boundaries, each with distinct personalities, free scaling, and custom skin import/export.
- **Session Recap**: Switch back to any idle conversation and a concise progress card floats above the droplet so you can pick up context immediately.
- **Floating Droplet & Metrics HUD**: Keep live generation speed (`tok/s`), time to first token (TTFT), Prompt Cache hit rate and TTL countdown, model pool quotas, and a per-step timeline within reach.
- **Background Audit Alerts & SSD Write Guard**: Tiered alerts when background security reviews quietly burn extra tokens, plus real-time `proc_pid_rusage` disk I/O monitoring that warns above the droplet if Antigravity starts thrashing your SSD (including early protection for affected builds).
- **Composer Status Bar & Rooftop Pets**: Anchored flush above the composer to display core metrics, with a click-to-expand integrated status drawer covering context breakdown, quotas, and **Daily Usage** (7-day trend, weekly reset cycle breakdown, dynamic quota calibration, and optional iCloud multi-Mac sync). Includes **native large-file drag-and-drop path insertion (bypassing the 200MB limit)**, **Swarm cyber dragon boat multi-pet collaboration**, auto-splitting around floating buttons, light/dark themes, 4 edge-glow styles, 13 interactive rooftop pets, and JSON template or script customization.
- **Codex (ChatGPT Desktop) Dual-Host Status Bar**: Runs independently side by side above Codex's composer with quotas, speed, per-step tool action details inside the drawer, and separate per-host appearance and rooftop pet preferences.

> **Quick Navigation**: [Window Corner Pets](#1-window-corner-pets) · [Session Recap](#2-session-recap) · [Live Metrics HUD & Guards](#3-live-metrics-hud-audit-alerts-and-ssd-write-guard) · [Composer Status Bar & Path Drop](#4-composer-status-bar-daily-usage-and-rooftop-pets) · [Codex Dual-Host Companion](#5-codex-chatgpt-desktop-dual-host-status-bar) · [Download & Install](#download-and-install)

---

## 1. Window Corner Pets

Desktop companions that perch along your Antigravity window while you work: they tuck away automatically while you drag or resize the window and peek back out once it settles, shifting to whichever edge has room so they stay out of your way. Alongside the 8 built-in characters, you can freely adjust scale or import and share custom skins.

### Automatic 4-Stage Edge Dodging (Top → Right → Left → Bottom-Left)

![Four-stage automatic edge dodging](docs/assets/corner-pet-husky-dodge.webp)

### Distinct Personalities and Reactions

Each companion reacts differently when you pet it, finish a task, hit an alert, or leave it idle:

**Red Sweater Fish** — Peak burnt-out office worker energy: rolls its eyes in mild disdain and droops its head while twitching its whiskers when petted, and gives a deadpan flat-eyed nod when a task completes.

![Red Sweater Fish interactions](docs/assets/corner-pet-fish-red-sweater.webp)

**Brown Polo Fish** — Perpetually startled office reflexes: one pat feels like a surprise tap on the shoulder from the boss—instant wide-eyed panic with nervously raised, trembling fins.

![Brown Polo Fish interactions](docs/assets/corner-pet-fish-brown-polo.webp)

**Dopey Fish** — Shy thumb-sucking goofball: zones out sucking its finger at idle and even hunts-and-pecks one-handed while typing without letting go; shrinks back shyly with half-closed eyes when petted, still clinging to its thumb.

![Dopey Fish interactions](docs/assets/corner-pet-fish-dopey.webp)

### Everyday Interactions and Smart Avoidance

| Cursor-Proximity Retreat | Head-Pat Interactions |
| :---: | :---: |
| ![Retreats behind edge showing only ears when cursor nears](docs/assets/corner-pet-shy-ears.webp) | ![Happy squint and blep when petted](docs/assets/corner-pet-petting.webp) |
| Automatically ducks behind the window edge with 100% click-through when your cursor approaches, so you never misclick a button | Click or stroke the top of its head for character-specific reactions—happy squints, eye rolls, or startled double-takes |

| Vertical Side-Edge Dragging | Idle Napping and One-Click Sleep |
| :---: | :---: |
| ![Dragging vertically along the side edge to adjust height](docs/assets/corner-pet-side-drag.webp) | ![Dozing off along the side edge](docs/assets/corner-pet-sleep.webp) |
| Drag up or down while perched on the left or right edge; each side independently remembers your preferred height | Dozes off automatically when idle (or via right-click to tuck it in) and wakes immediately when you type or click |

### 8 Official Desktop Companions

| <img src="docs/assets/pet-avatar-golden-cat.webp" width="96" alt="Golden Cat" /> | <img src="docs/assets/pet-avatar-corgi-red-scarf.webp" width="96" alt="Red Scarf Corgi" /> | <img src="docs/assets/pet-avatar-corgi-caramel-bowtie.webp" width="96" alt="Caramel Bowtie Corgi" /> | <img src="docs/assets/pet-avatar-husky.webp" width="96" alt="Cheeky Husky" /> |
| :---: | :---: | :---: | :---: |
| **Golden Cat** | **Red Scarf Corgi** | **Caramel Bowtie Corgi** | **Cheeky Husky** |
| Plump, purring golden tabby with rich animations | Energetic short-legged corgi in a festive red scarf | Dapper little corgi sporting a plaid bowtie | Blue-and-brown eyes with a playful tilt and blep |

| <img src="docs/assets/pet-avatar-samoyed.webp" width="96" alt="Samoyed" /> | <img src="docs/assets/pet-avatar-fish-red-sweater.webp" width="96" alt="Red Sweater Fish" /> | <img src="docs/assets/pet-avatar-fish-brown-polo.webp" width="96" alt="Brown Polo Fish" /> | <img src="docs/assets/pet-avatar-fish-dopey.webp" width="96" alt="Dopey Fish" /> |
| :---: | :---: | :---: | :---: |
| **Samoyed** | **Red Sweater Fish** | **Brown Polo Fish** | **Dopey Fish** |
| Sky-blue bell collar and signature cheerful smile | Deadpan office fish that rolls its eyes when petted | Perpetually startled look—instant pupil tremor on contact | Shy thumb-sucker that types one-handed |

---

## 2. Session Recap

Juggling several conversations and losing track of where you left off? When you switch back to any idle session, a concise **Session Recap** card floats above the droplet to show **what was just completed and what needs confirmation next**, while highlighting current context usage (shifting to amber or red as utilization climbs).

### Live Recap on Session Switch

![Recap card popping up and updating seamlessly on session switch](docs/assets/en/recap-session-switch.webp)

### Automatic Light/Dark Adaptation and Zero-Wait Experience

| Recap Card on Light Windows | Recap Card on Dark Windows |
| :---: | :---: |
| ![Light mode recap card](docs/assets/en/recap-light-card.webp) | ![Dark mode recap card](docs/assets/en/recap-dark-card.webp) |
| Adapts automatically to light backdrops; highlights elevated context usage in amber | Switches to high-contrast dark frosted glass on dark workspaces without glare |

| Unsummarized Session: Instant Last Q&A | Background Summary Ready: Seamless Upgrade |
| :---: | :---: |
| ![Instant last Q&A fallback while summarizing in background](docs/assets/en/recap-fallback-loading.webp) | ![Refreshes in place into a concise cached summary](docs/assets/en/recap-upgraded-dark.webp) |
| Shows the latest prompt and reply immediately with zero wait while a summary is prepared | Refreshes in place into a concise summary and caches it for instant display next time |

- **Flexible Summary Backends**: Reuse your local `Antigravity` or `Codex` quota, connect any OpenAI-compatible API or local model server (Ollama, LM Studio, MLX, etc.), or stick with the pure local Q&A fallback (zero tokens consumed).
- **Quiet by Design**: Remains visible until you send a new message in that session by default, or switch to a timed auto-fade—and dismiss anytime with the top-right `×`.

---

## 3. Live Metrics HUD, Audit Alerts, and SSD Write Guard

### Floating Droplet and Metrics HUD

At rest, AgyPulse collapses to a `42×42` translucent liquid droplet in the window corner displaying live generation speed and a context ring. Hover or click to expand the full HUD for generation speed (`tok/s`), TTFT, Prompt Cache hit rate and TTL countdown, multi-pool model quotas, and per-step timing details (with pin-to-stay and one-click hover command copy).

![Floating droplet and expanded metrics HUD overview](docs/assets/en/feature-panel-annotated.webp)

### Background Audit High-Usage Alerts

When background security audits trigger repeatedly in long sessions and quietly burn substantial tokens and quota, AgyPulse displays tiered warning or critical alerts beside the droplet—showing extra token usage, share of the current session, and estimated quota impact so you can inspect triggering steps or start a fresh session before wasting more quota.

| Light Appearance · Audit High-Usage Warning | Dark Appearance · Sustained High-Usage Alert |
| :---: | :---: |
| ![Light mode amber audit high-usage warning](docs/assets/en/audit-alert-light.webp) | ![Dark mode coral-red sustained high-usage alert](docs/assets/en/audit-alert-dark.webp) |
| Amber warning showing recent triggering actions and session share | Coral-red alert at critical thresholds recommending splitting into shorter sessions |

### SSD Write Guard (Anti-SSD-Burn Real-Time Monitor)

To protect your drive from runaway background log rewrites (such as the task-log rewrite issue or any unexpected future disk spike), AgyPulse samples Antigravity's process group (`language_server`, main app, helpers) directly via macOS kernel `proc_pid_rusage` deltas on a background utility queue—zero subprocesses, zero main-thread blocking, and zero idle redraws:

| Light Appearance · SSD Write Guard Alert | Dark Appearance · SSD Write Guard Alert |
| :---: | :---: |
| ![Light mode SSD write spike alert above droplet](docs/assets/en/disk-write-alert-light.webp) | ![Dark mode SSD write spike alert above droplet](docs/assets/en/disk-write-alert-dark.webp) |
| Real-time MB/s & total GB written with per-process breakdown | Auto-detects active large `.log` files and staged `2.41+` fixes |

- **Universal Fallback + Early Guard**: Alerts any Antigravity build on sustained high disk writes (`10 / 20 / 50 MB/s` configurable threshold, `80+ MB/s` critical, `200+ MB/s` instant spike), and automatically lowers the warning bar to `5 MB/s` on at-risk App builds through `2.41.0`, except stable `2.40.1`. Google notes reduced background writes in `2.40.1` and `2.41.1`; the current recommendation is `2.41.1`. Rate-based alerts still apply.
- **Actionable One-Click Tools**: Jump into the expanded HUD to inspect physical vs. logical rates, reveal the growing `.log` file directly in Finder, or snooze for 30 minutes (auto-resumes if severity escalates).

---

## 4. Composer Status Bar, Daily Usage, and Rooftop Pets

A compact companion bar anchored along the top edge of Antigravity's composer—giving you the active model, context percentage, cache hit rate, and quota status at a glance. It adapts automatically to light and dark workspaces, expands into an integrated status drawer on click, accepts direct large-file drops to insert paths, and pairs with the Swarm cyber dragon boat, ambient edge glows, and rooftop pets.

### Click-to-Expand Integrated Status Drawer

![Click status bar to expand the integrated status drawer](docs/assets/en/statusbar-drawer-expand.webp)

| Light Appearance · Integrated Status Drawer | Dark Appearance · Integrated Status Drawer |
| :---: | :---: |
| ![Light mode integrated status drawer](docs/assets/en/statusbar-drawer-light.webp) | ![Dark mode integrated status drawer](docs/assets/en/statusbar-drawer-dark.webp) |

- **In-Place Expansion, No Window Switching**: Click the status bar to smoothly expand the Liquid Glass detail drawer downward or upward; click again to collapse and keep typing.
- **Full Context Breakdown**: Shows context percentage alongside the auto-compaction threshold, 4-category context composition, Top 4 single-step net deltas, and growth trajectory—hover any segment for exact token counts and percentages.
- **Synced Quotas and Pet Reactions**: Tracks 5-hour and weekly quotas alongside cache hit rate and speed, while your rooftop pet hops in sync when the drawer opens.

### Native Large-File Drag-and-Drop Path Insertion (Bypass the 200MB Limit)

![Dropping a 428MB video onto the status bar to insert its absolute path](docs/assets/en/statusbar-path-drop.webp)

Antigravity's native drop zone rejects files larger than 200MB as well as folders and certain document types. Drop **any file, video, folder, or multi-selection directly onto the status bar** to insert normalized absolute paths so the agent can read them directly from disk:

- **Zero-Interference Native Drop Target**: Accepts drops natively via AppKit while leaving Antigravity's composer below untouched for inline image previews.
- **Strict Validation & Safe Fallback**: Verifies window ownership and input focus before inserting via the host's Paste menu; if focus cannot be safely confirmed, it copies the paths to your clipboard and prompts you to press `⌘V`—never pasting into the wrong window.
- **Right-Click Shortcuts**: Insert file paths straight from your clipboard or open the system picker (`NSOpenPanel`) to select multiple files and folders.

### Daily Usage, 7-Day Trend & Multi-Mac Sync

Hover the **Today** column inside the integrated drawer (or pin it on the status bar) to inspect your daily token budget across every Antigravity session:

| Light Appearance · Daily Usage & 7-Day Trend | Dark Appearance · Daily Usage & 7-Day Trend |
| :---: | :---: |
| ![Light mode daily usage and 7-day trend card](docs/assets/en/daily-usage-card-light.webp) | ![Dark mode daily usage and 7-day trend card](docs/assets/en/daily-usage-card-dark.webp) |
| Full input / cached / output breakdown, 7-day bars & cycle total | Multi-Mac iCloud breakdown and dynamic quota calibration |

- **7-Day History & Weekly Cycle Breakdown**: Visualizes the past 7 days side by side with your current weekly quota cycle total, plus split tracking across weekly quota resets (pre-reset vs. post-reset drop).
- **Dynamic Quota Calibration**: Learns from real measured quota drops to estimate each session's weekly quota percentage impact (`Est. session weekly`).
- **Conflict-Free iCloud Multi-Mac Sync (Optional)**: Toggle on in **Settings → General → Multi-Mac Daily Sync** so each Mac writes a single per-device JSON shard to iCloud Drive—merging today's totals across machines with zero file conflicts.

### Swarm Cyber Dragon Boat & Multi-Pet Collaboration

![Swarm cyber dragon boat with rotating spotlight callouts](docs/assets/en/statusbar-swarm-dragonboat.webp)

When multiple agents collaborate on a task, a **transparent cyber-silver dragon boat** glides across the status bar rooftop: the coordinator beats the drum up front while teammates row or nap in sync, and a **rotating spotlight callout** highlights each active agent's current task before celebrating together with confetti when finished.

![Multiple rooftop pets collaborating along the status bar](docs/assets/statusbar-swarm-pets.webp)

### Auto-Avoidance, Rooftop Parkour, and Customization

![Status bar automatically splitting around the scroll-to-bottom button](docs/assets/statusbar-split-husky.webp)

- **Smart Yielding and Parkour**: When Antigravity's "Scroll to bottom ↓" button or an input popover appears, the status bar smoothly splits left and right to clear a lane, and rooftop pets hurdle or weave right past it.
- **Dual-Track Customization**: Beyond built-in metric presets, tailor bar text, colors, and segments using JSON templates or external scripts.

### 4 Bottom-Edge Glow Styles (Light vs. Dark)

| Style and Visual Character | Light Appearance | Dark Appearance |
| :--- | :---: | :---: |
| **Classic Hairline**<br>Clean 1.5pt gradient beam gliding steadily along the bottom edge | ![Classic Hairline Light](docs/assets/statusbar-motion-plain-line.webp) | ![Classic Hairline Dark](docs/assets/statusbar-motion-plain-line-dark.webp) |
| **Soft Bottom Glow**<br>Gentle upward elliptical glow layered softly above the bottom beam | ![Soft Bottom Glow Light](docs/assets/statusbar-motion-soft-diffusion.webp) | ![Soft Bottom Glow Dark](docs/assets/statusbar-motion-soft-diffusion-dark.webp) |
| **Glow + Glass Reflection**<br>Soft diffusion paired with internal glass refraction and a top-edge highlight | ![Glow + Glass Reflection Light](docs/assets/statusbar-motion-diffusion-reflect.webp) | ![Glow + Glass Reflection Dark](docs/assets/statusbar-motion-diffusion-reflect-dark.webp) |
| **Subtle Micro Glow**<br>Low-profile ambient halo designed for quiet, distraction-free coding | ![Subtle Micro Glow Light](docs/assets/statusbar-motion-subtle-diffusion.webp) | ![Subtle Micro Glow Dark](docs/assets/statusbar-motion-subtle-diffusion-dark.webp) |

### All 13 Interactive Rooftop Pets (Light vs. Dark)

| Companion and Details | Light Appearance | Dark Appearance |
| :--- | :---: | :---: |
| **Orange Tabby · Striped coat & sky-blue collar** | ![Orange Tabby Light](docs/assets/statusbar-pet-orange-cat.webp) | ![Orange Tabby Dark](docs/assets/statusbar-pet-orange-cat-dark.webp) |
| **Ragdoll Cat · Pearl white & icy blue eyes** | ![Ragdoll Cat Light](docs/assets/statusbar-pet-ragdoll-cat.webp) | ![Ragdoll Cat Dark](docs/assets/statusbar-pet-ragdoll-cat-dark.webp) |
| **Black Cat · Obsidian coat & amber-gold eyes** | ![Black Cat Light](docs/assets/statusbar-pet-black-cat.webp) | ![Black Cat Dark](docs/assets/statusbar-pet-black-cat-dark.webp) |
| **Calico Cat · Cream-white with warm orange patches** | ![Calico Cat Light](docs/assets/statusbar-pet-calico-cat.webp) | ![Calico Cat Dark](docs/assets/statusbar-pet-calico-cat-dark.webp) |
| **Corgi · Short-legged trot & emerald collar** | ![Corgi Light](docs/assets/statusbar-pet-corgi.webp) | ![Corgi Dark](docs/assets/statusbar-pet-corgi-dark.webp) |
| **Shiba Inu · Dot eyebrows & curly fluffy tail** | ![Shiba Inu Light](docs/assets/statusbar-pet-shiba.webp) | ![Shiba Inu Dark](docs/assets/statusbar-pet-shiba-dark.webp) |
| **Husky · Cool silver-gray mask & icy blue eyes** | ![Husky Light](docs/assets/statusbar-pet-husky.webp) | ![Husky Dark](docs/assets/statusbar-pet-husky-dark.webp) |
| **Golden Retriever · Creamy gold & gentle floppy ears** | ![Golden Retriever Light](docs/assets/statusbar-pet-golden-retriever.webp) | ![Golden Retriever Dark](docs/assets/statusbar-pet-golden-retriever-dark.webp) |
| **Western Zombie · Band-Aid & cute shuffling steps** | ![Western Zombie Light](docs/assets/statusbar-pet-western-zombie.webp) | ![Western Zombie Dark](docs/assets/statusbar-pet-western-zombie-dark.webp) |
| **Chinese Jiangshi · Qing official cap & twin-foot hops** | ![Chinese Jiangshi Light](docs/assets/statusbar-pet-chinese-zombie.webp) | ![Chinese Jiangshi Dark](docs/assets/statusbar-pet-chinese-zombie-dark.webp) |
| **Hoop Chick · Center-part hair, rooftop dribbling & jump shots** | ![Hoop Chick Light](docs/assets/statusbar-pet-basketball-chick.webp) | ![Hoop Chick Dark](docs/assets/statusbar-pet-basketball-chick-dark.webp) |
| **Santa's Sleigh · Red-nosed Rudolph leading a gilded sleigh** | ![Santa's Sleigh Light](docs/assets/statusbar-pet-western-santa-sleigh.webp) | ![Santa's Sleigh Dark](docs/assets/statusbar-pet-western-santa-sleigh-dark.webp) |
| **Aobai's Sleigh · Crimson official cap, gold-brocade cloak & swaying lantern** | ![Aobai's Sleigh Light](docs/assets/statusbar-pet-aobai-sleigh.webp) | ![Aobai's Sleigh Dark](docs/assets/statusbar-pet-aobai-sleigh-dark.webp) |

> **Hoop Chick Shot Close-Up**: Stops mid-run to raise a transparent backboard and swish a three-pointer.
>
> ![Hoop Chick raising a transparent backboard to sink a shot](docs/assets/statusbar-hoop-chick.webp)

### Live Settings Preview Stage

Preview Liquid Glass translucency tiers, light/dark backdrop contrast, and rooftop pet styles directly inside Settings without switching back to your editor:

| 4 Liquid Glass Material Tiers | Dual Light/Dark Backdrop Preview | Status Bar & Rooftop Pet Picker |
| :---: | :---: | :---: |
| ![Four Liquid Glass material tiers](docs/assets/en/settings-panel-stage.png) | ![Light and dark backdrop preview](docs/assets/en/settings-droplet-stage.png) | ![Status bar and rooftop pet preview](docs/assets/en/settings-pet-stage.png) |

---

## 5. Codex (ChatGPT Desktop) Dual-Host Status Bar

In addition to Antigravity 2.0, AgyPulse now natively supports **Codex (ChatGPT Desktop)**—running independently side by side above each host's composer:

| Light Appearance · Codex Status Bar Drawer | Dark Appearance · Codex Status Bar Drawer |
| :---: | :---: |
| ![Codex light status bar drawer](docs/assets/en/codex-statusbar-light.webp) | ![Codex dark status bar drawer](docs/assets/en/codex-statusbar-dark.webp) |
| Anchored flush above Codex's composer with 5h/weekly quotas, speed & today's usage | Matches dark workspaces and breaks down per-step tool actions (Edit / Run / Read) |

- **Semantic Tool Action Breakdown**: Surfaces per-step action labels (`Run`, `Edit`, `Read`, `Reply`) and exact token deltas directly inside the expandable drawer.
- **Independent Per-Host Preferences**: Configure separate status bar scale, edge-glow motion style, and rooftop companion for Antigravity and Codex.
- **Project Rail Clearance**: Automatically yields around Codex's attached project rail and popovers so controls stay unobstructed and clickable.

---

## Why AgyPulse

1. **Zero Client Modification, Update-Safe**: Runs as an independent out-of-process app without unpacking binaries or injecting into Antigravity or Codex. Frequent host updates won't break it, and quitting AgyPulse never interrupts an active conversation.
2. **Host-Matched Light and Dark Appearance**: Using a dark-mode host window on a light macOS desktop? Overlays switch automatically to dark frosted glass instead of harsh white panels, with 100% click-through across transparent areas.
3. **Full Metric Visibility & Hardware Protection**: Generation speed, TTFT, Prompt Cache hit rate and TTL countdown, per-pool quotas, daily/7-day usage trends, background audit alerts, and real-time SSD write-spike protection are always clear at a glance.
4. **Two Companion Layers, Playful Yet Restrained**: Rooftop pets, the Swarm cyber dragon boat, and Window Corner Pets each stay in their lane—quiet company while you focus, automatically hiding when windows move or become occluded.
5. **Local-First with Clear Privacy Boundaries**: Reads local state read-only and never uploads prompts or source code; model settings, custom API keys, and optional iCloud daily token shards stay under your own control.

---

## Download and Install

Download the latest notarized Universal Binary `AgyPulse-macOS-universal.zip` (supports both Apple Silicon and Intel Macs) from [GitHub Releases](https://github.com/hangox/AgyPulse/releases), unzip it, and drag `AgyPulse.app` into `/Applications`.

Built-in automatic update checks are powered by [Sparkle 2](https://sparkle-project.org/) with EdDSA signature verification.

---

## Requirements

- **OS**: macOS 14.0 (Sonoma) or later (Universal Binary for Apple Silicon & Intel; automatically enables full native Liquid Glass rendering on macOS 26 / 27)
- **Build & Dev Tools**: Xcode 26 / 27+ (with macOS 26+ SDK) / Swift 6.2+, plus optional [Bun](https://bun.sh/) (for the `.app` packaging script) and [SwiftLint](https://github.com/realm/SwiftLint)

---

## Build from Source

```bash
# 1. Debug build
swift build

# 2. Run the full test suite
swift test

# 3. Strict linting
swiftlint --strict

# 4. Run the debug executable directly
swift run AgyPulse

# 5. Build Release and assemble Universal (arm64 + x86_64) dist/AgyPulse.app with local ad-hoc signing
#    Append --arch arm64 or --arch x86_64 to build a single architecture
bun scripts/build-app.ts --adhoc --no-install
```

> Tip: If you have an Apple Developer ID or Apple Development certificate installed locally, omit `--adhoc` so the script signs with a stable identity (or specify one via `AGYPULSE_SIGN_IDENTITY`). This avoids having to re-grant macOS Accessibility permission after each rebuild.

---

## System Permissions and Privacy

AgyPulse follows least-privilege and local-first principles (see [SECURITY.md](SECURITY.md) for full details):

| Permission | Purpose | Fallback Behavior |
|---|---|---|
| **Accessibility** | Track Antigravity / Codex window moves/resizes, locate the composer input box, match the active conversation, insert dropped paths, and drive smart pet avoidance | Falls back to low-frequency window polling; core droplet and HUD remain usable |

Appearance follows the host’s local theme and falls back to macOS. Click the appearance button in the expanded panel or status bar drawer to cycle modes. Right-click to choose a mode and glass clarity.

### Anonymous Install and Upgrade Telemetry (No Daily Heartbeats)

To understand version adoption, official notarized builds of AgyPulse send a single anonymous technical event only on **first install** (`app_installed`) and **version upgrade** (`app_upgraded`, including `from_version` and `to_version`). **Routine launches and everyday usage on the same version make 0 network requests—strictly no daily heartbeats:**

- **Only 7 purely technical fields + IP collection disabled**:
  - `distinct_id` (locally generated random UUID v4; never collects hardware UUID, MAC address, hostname, or username), `app_id` (fixed `"agypulse"`), `app_version`, `build`, `arch` (`arm64` / `x86_64`), `os_major` (macOS major version), and `locale` (system locale identifier), with `"$ip": null` explicitly set in the payload to disable server-side IP logging.
- **Disabled by default in self-compiled builds**: Telemetry keys in `Resources/Info.plist` are left empty by default, and all `#if DEBUG` builds are automatically disabled in code.
- **Opt out or reset anytime**: Turn off **Send Anonymous Install & Version Analytics** or click **Reset Anonymous Analytics ID** under **Settings → General → Privacy & Analytics**.

---

## Module Structure

```text
├── Package.swift                 # SwiftPM manifest (AgyPulseCore + AgyPulse + Sparkle)
├── Sources/
│   ├── AgyPulseCore/             # Headless core engine (parsers, metric estimators, state machines & motion logic)
│   └── AgyPulse/                 # macOS app entry point, MenuBarExtra, companion overlays & SwiftUI views
├── Tests/
│   ├── AgyPulseCoreTests/        # Core engine unit tests
│   └── AgyPulseAppTests/         # Window tracking, panel pool & appearance scheduler tests
├── Resources/                    # App icon, Info.plist, 8 Window Corner Pets & dragon boat assets
├── scripts/
│   └── build-app.ts              # Universal Release build & .app bundling script
└── docs/
    ├── architecture.md           # System architecture & implementation notes
    ├── assets/                   # Images and animated WebPs used in README
    └── product/                  # Product features & UI metrics documentation (droplet, HUD, timeline & cache)
```

- Product features & UI metrics reference (Chinese): [docs/product/README.md](docs/product/README.md) (including [Step Timeline & Cache Hit Guide](docs/product/timeline-and-cache.md))
- Contributing & architecture guide: [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/architecture.md](docs/architecture.md)

---

## License

Released under the [MIT License](LICENSE). Automatic updates are powered by [Sparkle](https://github.com/sparkle-project/Sparkle) (MIT License).
