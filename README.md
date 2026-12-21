# AIQuotaBar

A single-file, native SwiftUI macOS menu bar app for tracking live **OpenAI Codex**, **Google Antigravity**, and **Claude Code** usage quotas, reset times, and 14-day cost/token history.

Powered under the hood by the [`codexbar`](https://github.com/steipete/CodexBar) CLI—rendered in a dark-glass SwiftUI `.window` popover instead of a native `NSMenu` (no jarring macOS blue hover highlight).

## What's included

- **Providers supported out of the box:**
  - **Codex (OpenAI)** — white `%` in the menu bar, monochrome card
  - **Antigravity (Google / Gemini)** — green `%` in the menu bar, Google Green card
  - **Claude Code (Anthropic)** — terracotta `%` in the menu bar, auto-detected (only appears if Claude is signed in on your Mac)
  - **Overview tab** — combined 5-hour quotas, Today / 30-day totals, and combined 14-day chart
- **Color-coded top bar:** Rendered as a non-template Retina `NSImage` (`isTemplate = false`) so macOS preserves per-provider colors instead of forcing monochrome.
- **Exact local reset times:** Displays real local timestamps (`Resets 10:42 PM`, `Resets tmrw 8:17 PM`, `Resets Dec 26, 5:32 PM`) without speculative pace/empty-time guesses.
- **Interactive 14-day bar chart:** Toggle between `Cost` and `Tokens` and hover any bar for that day's exact breakdown.
- **Zero Xcode / Electron bloat:** Compiles directly with `swiftc` from Apple Command Line Tools into a tiny native `.app` bundle (`LSUIElement = true`, no Dock icon).

## Requirements

- macOS 13+ with Xcode Command Line Tools (`xcode-select --install`)
- [`codexbar`](https://github.com/steipete/CodexBar) CLI:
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

To also register a `LaunchAgent` so it starts automatically on login:

```bash
./build.sh --login
```

## Architecture (for humans & coding agents)

Everything lives in one file: `Sources/AIQuotaBar.swift`.

- **Data layer (`QuotaStore`):** Every 5 minutes (and on manual refresh), spawns `codexbar usage --provider <name> --format json` and `codexbar cost --provider <name> --format json` concurrently in a detached `Task` off the main thread.
- **CLI resolution:** Checks `/opt/homebrew/bin/codexbar`, `/usr/local/bin/codexbar`, `~/.local/bin/codexbar`, then falls back to `/usr/bin/env codexbar`.
- **No SwiftUI macro plugin dependency:** All view state (`tab`, `metric`, `hoveredDayID`) lives as `@Published` properties on `QuotaStore` (`ObservableObject`) rather than `@State`, so `swiftc -O -parse-as-library` compiles cleanly with plain Command Line Tools (no full Xcode install required).
- **Colored menu bar text (`renderMenuBarBadge`):** Draws an `NSAttributedString` into an `NSImage` with `isTemplate = false` so `MenuBarExtra` keeps per-provider colors.

## Need another provider or tweak? Ask your agent to make it.

`codexbar` already supports dozens of providers (`cursor`, `copilot`, `gemini`, `openrouter`, `kimi`, `vertexai`, etc.). Because the entire app is one readable Swift file + a 40-line `build.sh`, you don't need to wait for a PR—just point your coding agent at `Sources/AIQuotaBar.swift` and ask it to add whatever you want:

1. Add a new case to `QuotaTab` and a `@Published` `ProviderData` property on `QuotaStore`.
2. Fetch `Self.fetchUsage(provider: "<name>")` and `Self.fetchCost(provider: "<name>")` in `QuotaStore.refresh()`.
3. Append its `(percent, NSColor)` entry in `QuotaStore.menuBarImage` and drop a PNG icon in `assets/`.
4. Re-run `./build.sh`.

## License

MIT
