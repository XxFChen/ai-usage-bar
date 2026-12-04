# AI Usage Bar

English | [中文文档](README.zh-CN.md)

A lightweight native macOS desktop floating bar & menu bar app to track **ChatGPT**, **Claude**, and **Gemini** **5-hour quotas**, **weekly quotas**, and **reset countdowns** at a glance.

## One-Line Install & Run (macOS 14+)

```bash
curl -fsSL https://raw.githubusercontent.com/XxFChen/ai-usage-bar/main/scripts/install.sh | bash
```

Or download `UsageBar-macOS-arm64.zip` directly from [Releases](https://github.com/XxFChen/ai-usage-bar/releases/latest), unzip, and drag `UsageBar.app` to Applications.

## Features

- **Desktop Floating Bar + Menu Bar**: Draggable translucent widget (`Always on Top` or `Desktop Level`) with one-click toggle between **Horizontal Bar** and **Vertical Cards**.
- **Real-Time Windows**: Remaining percentage, color-coded health bar, exact reset time, and live countdown for both **5-hour** and **weekly (7-day)** limits.
- **Bilingual UI**: Switch between **中文** and **English** instantly from the bar, menu bar popover, or Settings.
- **Privacy First**: Pure native SwiftUI (~1.5 MB), zero telemetry, tokens stored locally in macOS Keychain / WebKit sandbox.

## Supported Providers

| Provider | Recommended Sign-In | Also Supports |
| --- | --- | --- |
| **ChatGPT** | Auto-reads `~/.codex/auth.json` (Codex CLI) or **In-App Login** | Manual OAuth Token |
| **Claude** | **In-App Login** (`claude.ai`) | Claude Code CLI / Keychain / Manual Token |
| **Gemini** | **Antigravity CLI (`agy`)** (`/usage`) | Paid GCP Code Assist / Manual Token |

## Build from Source

```bash
git clone https://github.com/XxFChen/ai-usage-bar.git && cd ai-usage-bar
./scripts/build-app.sh && open dist/UsageBar.app
```

Run core tests (works with Command Line Tools, no full Xcode required):

```bash
swift run UsageBarSelfTest
```

## License

[MIT](LICENSE)
