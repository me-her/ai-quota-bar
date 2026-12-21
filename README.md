# AIQuotaBar

A lightweight, native SwiftUI macOS menu bar app for tracking live **OpenAI Codex** and **Google Antigravity** usage quotas, reset times, and 14-day cost/token history.

Powered under the hood by the [`codexbar`](https://github.com/steipete/CodexBar) CLI—rendered in a clean dark-glass SwiftUI `.window` popover instead of a native `NSMenu` (no jarring blue hover highlight).

## Features

- **Color-coded menu bar readout:** White `%` for Codex, green `%` for Antigravity—readable at a glance without clicking.
- **Segmented tabs:** Switch between **Antigravity**, **Codex**, and **Overview**.
- **Exact local reset times:** Shows when your 5-hour and weekly windows reset in your local timezone.
- **Cost & token analytics:** Live Today / 30-day totals + an interactive 14-day bar chart with `Cost` / `Tokens` toggle and hover breakdown.
- **Zero dependencies beyond `codexbar` + macOS:** Single-file SwiftUI app compiled directly with `swiftc`, no Xcode project or Electron runtime.

## Requirements

- macOS 13+ with Xcode Command Line Tools (`xcode-select --install`)
- [`codexbar`](https://github.com/steipete/CodexBar) CLI installed:
  ```bash
  brew install --cask steipete/tap/codexbar
  ```

## Install

```bash
git clone https://github.com/me-her/ai-quota-bar.git
cd ai-quota-bar
chmod +x build.sh
./build.sh
```

To also start automatically at login:

```bash
./build.sh --login
```

## License

MIT
