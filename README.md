# AIStatus

> **Native macOS 15+ menu bar quota monitor for AI coding tools** — glance at remaining quota & reset timers for **OpenAI Codex**, **Google Antigravity**, and **Grok Bot** without leaving your workflow.

English | [简体中文](./README.zh-CN.md)

<p align="center">
  <img src="./doc/assets/popover-en.png" alt="AIStatus Popover Preview (English)" width="380" />
</p>

---

## Features

- **Zero-Config Local Read-Only Discovery**:
  - **OpenAI Codex**: Reads `~/.codex/auth.json` (read-only) to query `wham/usage` directly with zero subprocess overhead (falls back to `codex app-server` if installed).
  - **Google Antigravity**: Auto-discovers running Antigravity 2.0 daemon (`~/.gemini/antigravity/daemon/*.json`) or local language server to query `RetrieveUserQuotaSummary` over loopback Connect-RPC, with graceful offline caching when the IDE is closed.
  - **Grok Bot**: Reads the desktop app's plaintext `sand-client-persistence/*.weekly-usage.cache` (strictly read-only; never touches encrypted `sand-secrets.json`), with fallback to `grokbot` CLI / local ledger.
- **Battery-Style Remaining % Mental Model**: All heterogeneous upstream metrics (`used_percent` vs `remainingFraction`) are normalized to `0%–100%` remaining quota, with conservative rounding (`floor`, and `<1%` when `0 < x < 1`).
- **3 Notch-Friendly Menu Bar Modes**:
  - **Smart Focus** (default): Shows icon + tightest provider code & remaining `%` with color alerts only when needed.
  - **Icon Only**: Minimal ~22pt status icon with alert badge dot.
  - **Compact Multi**: Side-by-side mini bars for all enabled providers (`CD` / `AG` / `GR`).
- **Bilingual UI (English & 简体中文)**: Automatically follows macOS system language, with instant live switching in **Settings → General**.
- **Built-In Doctor & System Citizenship**:
  - One-click **Diagnostics (Doctor)** panel + macOS Keychain manual token override.
  - Pure **Swift 6 + SwiftUI** with **zero external dependencies**, `LSUIElement` (no Dock icon), `SMAppService` launch at login, `NSWorkspace` sleep/wake & `NWPathMonitor` offline awareness, and jitter-safe low-quota notifications.

---

## Quick Start

Requires **macOS 15.0 (Sequoia)+** and **Swift 6.0+** (works with Apple Command Line Tools alone — no full Xcode.app required!).

```bash
# 1. Run all unit tests
swift test --package-path Packages/AIStatusKit

# 2. Build & package Release AIStatus.app
./scripts/build-app.sh

# 3. Launch in your menu bar
open dist/AIStatus.app
```

---

## Architecture & Documentation

AIStatus follows a **Thin App Shell (`App/`) + Local Swift Package (`Packages/AIStatusKit/`)** layout so adding/modifying Swift files never touches `.xcodeproj` and all core logic is testable via `swift test`.

- [`AGENTS.md`](./AGENTS.md) — Engineering guardrails, Swift 6 concurrency & read-only security rules (for both humans and AI coding agents).
- [`CONTRIBUTING.md`](./CONTRIBUTING.md) — Onboarding checklist, Git conventions, and SOP for adding new providers.
- [`doc/00-overview.md`](./doc/00-overview.md) ~ [`doc/04-roadmap-and-handoff.md`](./doc/04-roadmap-and-handoff.md) — Full product, UI/UX, architecture (ADRs), provider protocol, and milestone specs.

---

## Privacy & Disclaimer

- **Strictly Read-Only**: AIStatus never modifies third-party client directories (`~/.codex/`, `~/.gemini/`, `~/Library/Application Support/Grok Bot/`) and never attempts to decrypt client-private secret files.
- **Local Only**: No telemetry, no analytics, no cloud backend. Manual overrides are stored exclusively in macOS Keychain.
- **Unofficial Tool**: AIStatus is an independent open-source utility and is not affiliated with, endorsed by, or sponsored by OpenAI, Google, or xAI.

---

## License

MIT License — see [`LICENSE`](./LICENSE) for details.
