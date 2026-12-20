# AI Dock

[![CI](https://github.com/gocat/ai-dock/actions/workflows/ci.yml/badge.svg)](https://github.com/gocat/ai-dock/actions/workflows/ci.yml)

[简体中文](README.md) · English

AI Dock is a native macOS menu bar utility for Codex weekly quota, cc-switch and Magpie usage, shared weekly budgets and connectivity checks. It shows a matching provider balance or plan allowance when available in Magpie. The VPN launcher is always within reach.

**Outer arc for quota. Center dot for connectivity.** A glance at the menu bar shows your remaining Codex weekly quota and the independent ChatGPT connectivity result, without opening the panel. The arc can instead follow a shared weekly budget across active local usage sources. Inspired by **iPhone duo**, the design packs the most useful information into one small icon.

## Quick install

### Ask your AI assistant

Copy this prompt to an AI assistant that can use a terminal on your Mac. A chat-only assistant can instead walk you through the commands:

> Help me install AI Dock on this Mac: https://github.com/gocat/ai-dock. Read README.en.md and install.sh first. Check macOS, Apple Command Line Tools, and the quota-reading dependency, then build from source, run self-tests, install, and open the app. Do not change my network settings, accounts, or credentials. If system tools or terminal access are missing, explain the required steps first.

### Or paste into Terminal

```sh
curl -fsSL https://raw.githubusercontent.com/gocat/ai-dock/main/install.sh | bash
```

The script downloads source from this repository, builds and tests it locally, then installs and opens the app. First installs go to `~/Applications/AI Dock.app`; rerunning updates an existing installation while retaining preferences and a backup of the old app. Quit AI Dock before updating. No `sudo` or paid developer membership is needed. You can [inspect the script](install.sh) first.

**Requires macOS 14+, Apple Command Line Tools, and Python 3.** If the compiler tools are missing, run `xcode-select --install`, finish Apple's installer, and rerun the command. The initial tool download can be large; build time depends on your Mac and network. Tested on Apple silicon; Intel is not device-tested.

Quota reads currently use the Codex CLI inside `/Applications/ChatGPT.app` and its existing login. A web account or a separately installed Codex CLI alone does not guarantee compatibility with this fixed path. Without it, quota is unavailable but network checks still work. The installer never requests credentials or changes proxy settings. The proxy launcher defaults to an installed Clash Verge; choose another local app in Settings.

**Why no DMG yet?** Honestly, I don't want to pay Apple's developer membership fee for this little utility right now. Making a DMG is free; developer signing and notarization are what make distribution smoother. For now, asking your AI assistant or pasting one command to build locally is convenient enough. A chat-only AI cannot install it for you, but can guide you.

![AI Dock showcase](docs/images/showcase-dark-en.jpg)

![Animated icon guide: outer arc shows quota; center dot shows OK, slow and unreachable](docs/images/icon-states-en.gif)

The animated guide is about 75 KB, with eased transitions and readable holds. The outer arc shows 100%, 50%, and 0% remaining quota. Green, orange, and red center dots mean OK, slow, and unreachable; orange matches the panel swatch. Zero quota does not mean a network failure; unknown quota uses a dashed arc. Examples show color mode, and connectivity does not establish VPN or Codex session health.

Supports light and dark appearances. This showcase renders native views with synthetic example data; the illustration predates the new monochrome Codex and Clash launcher icons. The actual status-panel material updates with the system appearance and background.

## Language

Open Settings and use the labeled Language menu on the left: **System**, **简体中文**, or **English**. Changes apply immediately and are saved locally. System mode uses Chinese when the system's preferred language is Chinese, and English otherwise.

## What it does

- Shows remaining Codex weekly quota, a progress bar, and the reset countdown.
- While cc-switch or Magpie is running, shows that source's local aggregate usage. Both cards remain visible when both apps are running. A source that actually covers Codex replaces the standalone Codex card; failures or uncovered sources keep the Codex card visible.
- Uses one weekly budget across every active usage source. If a source covers Codex, its Codex spend is already part of that source total; otherwise the budget reflects the available services rather than inventing a native Codex dollar amount.
- Independently measures HTTPS response times to ChatGPT and Google while the selected proxy app is running. The connectivity row disappears when that app exits.
- Keeps a round, icon-only VPN launcher at the bottom right even when the app is closed. Click to open the selected app or choose one if unavailable. It never connects a VPN or changes network settings. Codex, cc-switch and Magpie launchers appear while running. Four entries use two rows.
- Provides manual refresh, monochrome menu bar mode (white: normal, gray: slow, red: unreachable; hollow: not checked), an optional failure sound, and quit confirmation. Lamp changes cross-fade; entering red flashes once in color mode and never flashes in monochrome mode. Reduce Motion disables these transitions.
- Keeps a compact, content-sized panel with 8 pt between cards and above the connectivity row. When the proxy is stopped, the connectivity row and launcher separator disappear, leaving compact spacing between the launcher row and usage card. Overview and Settings replace each other in one persistent, top-anchored panel whose height follows its content. Its outer edge stays 5 pt from the menu bar, matching native menu extras. It uses AppKit's `.hudWindow` material and tracks the system light/dark appearance live. Usage cards and launchers share a neutral gray surface; pointer hover adds a grayscale highlight. The appearance-aware 1 pt separator uses white at 14% opacity in dark mode instead of the system separator, which resolves nearly black over the HUD material.

Quota refreshes every 5 minutes; cc-switch usage is re-read on the same cadence, and network checks run every 30 seconds. Wake from sleep triggers one extra refresh about 5 seconds later, with duplicate wake notifications merged into a single pass. A slow result changes the status only. Connectivity failures never open a modal alert: the menu-bar lamp and the panel are the only visual signal. Enabling the optional failure sound plays an immediate preview; it then fires at most once per incident after 2 consecutive ChatGPT failures, with a 30-minute minimum interval. Three successful checks rearm it. Google never triggers the sound. Reminder state resets when the app restarts.

## Build and run

Requires macOS 14+, Apple Command Line Tools, and Python 3. Only the current Apple silicon development Mac has been device-tested.

```sh
bash build.sh
'build/AI Dock.app/Contents/MacOS/CodexCompanion' --self-test
open 'build/AI Dock.app'
```

The build is locally ad-hoc signed, not Developer ID signed or notarized. No notarized installer is provided. Build scripts regenerate the original application icon; no account credentials or network downloads are needed to compile and run self-tests. Signing happens on a copy in the temporary directory and the finished bundle is copied back, because this source folder sits in a synced location whose metadata is re-added asynchronously. A GitHub Actions workflow (`macos-26`) runs the same build and self-test on every push and pull request; local `--self-test` output should match CI.

Quota reads currently require the Codex CLI bundled at `/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex` and its existing authenticated account. The app invokes `app-server --stdio` and `account/rateLimits/read`; it does not read authentication files directly. The CLI account may differ from the account selected in a desktop UI. Only the reported Codex weekly window is supported. Missing or failed quota data is shown as unavailable.

Select a local proxy application in Settings. Clash Verge is the compatibility default when installed. Dependencies are not automatically installed.

### Check an installed build

```sh
defaults read "/Applications/AI Dock.app/Contents/Info" CFBundleShortVersionString
```

1. **Version**: the command above should print the candidate you installed (adjust the path for a `~/Applications` install).
2. **Menu-bar colours**: the outer arc is the weekly quota; a slow center dot should be the same orange as the panel swatch, with green for normal and red for unreachable.
3. **No modal alert**: turn off the proxy or disconnect the network, then wait for 2 consecutive probes. Only the icon and panel should change; no modal alert appears. An enabled failure sound may fire once on the second failure.
4. **Rollback**: quit the app and move the backup directory printed by the installer (`/Applications/.ai-dock-backup.*/AI Dock.app`) back to the original location.

## Network and privacy

| Target | Endpoint | Successful response |
| --- | --- | --- |
| ChatGPT | `https://chatgpt.com/cdn-cgi/trace` | HTTPS 200 from the same host |
| Google | `https://www.google.com/generate_204` | HTTPS 204 from the same host |

Probes use ephemeral URLSession instances without app-supplied credentials or cookies. Response bodies are discarded, not logged. Requests follow system networking and proxy rules; different hosts may take different routes. Reachability does not establish VPN connectivity or Codex session health.

AI Dock opens `~/.cc-switch/cc-switch.db` read-only and aggregates `proxy_request_logs` while cc-switch runs. It never selects `settings_config` or credentials. While Magpie runs, AI Dock reads `/v1/magpie/usage` (today and Monday through today) and `/v1/magpie/quotas` on `127.0.0.1:3425`. It matches active providers and opaque key identifiers in memory, without persisting account IDs or reading API keys.

Provider balances retain their original currency. Custom providers may need a Balance URL and Balance field in Magpie. Unmatched balances are unknown. The separate weekly budget resets Monday at local midnight and uses estimated costs. Unpriced requests keep their counts and tokens but suppress incomplete spending totals and budget percentages. The budget is stored in USD and displayed in CNY in Chinese using Magpie's cached exchange rate.

For Sub2API-compatible `GET /v1/usage`, CC Switch can use its built-in Sub2API template. AI Dock reads balances through local Magpie, without handling relay keys. Magpie interprets `remaining` as USD by default; configure the Balance field explicitly for other units. If the endpoint supplies `status` and RFC 3339 `updated_at`, use the following mapping without the `@` suffix:

```text
Remaining: remaining; Unit: unit; Scope: scope; Status: status; Updated: updated_at
```

Supported units are `CNY`, `USD`, `credits` and `tokens`. `Scope: scope;` is optional. Scope is `shared_pool`, `individual` or `unknown`. Only fresh `ok` readings display amounts. A `stale` status or a sample at least 15 minutes old prompts a refresh. Missing values are not zero; the labelled mapping ignores negative sentinels such as `-1`. Plain balances still work.

Language, latency threshold, monochrome mode, sound, and a bookmark for the selected app are stored locally. Launch at login is opt-in and managed by the system login-item service. The app does not change login credentials or network settings. This describes the app's code, not a complete traffic audit of the Codex CLI or system dependencies.

## Performance and limitations

The current schedule implies up to 240 HTTPS checks and 12 CLI launches per hour. A single idle sample showed about 57 MiB of memory and 0.0% CPU; this is not a battery-life measurement. A closed panel only updates the menu-bar item instead of rebuilding its view tree, which changes AppKit work but not the request count. See [performance research](PERFORMANCE.md) for remaining proposals and the validation plan.

Real expired-login cases, extended sleep/wake testing, and broader OS/architecture coverage remain pending. Multi-account, other AI providers, WorkBuddy, Doubao Work, and Windows support are future research, not shipped features. See [product scope](PRODUCT.md) and [validation](VALIDATION.md).

## License

Original project code: [MIT](LICENSE), Copyright (c) 2026 gocat. Third-party trademarks, artwork, and system symbols do not gain additional permissions through this project's license. See [third-party notes](THIRD_PARTY.md).

## 1.0 candidate

Local candidate `1.0.0-rc.28` (build 49) is not a final release. The panel uses a persistent, top-anchored native window like Magpie; overview and Settings replace each other in place. Its outer edge stays 5 pt from the menu bar, and its background uses AppKit's `.hudWindow` material while following the system light/dark appearance live. The dark-mode separator is a 1 pt white hairline at 14% opacity; it no longer uses the system `NSBox.separator`, which resolves nearly black over the HUD material. The status icon always toggles on click: the first click opens the panel and the next closes it; launch no longer opens it automatically. The status item's light fill and transparent click target share one fixed 36×24 pt geometry above the status-item host, so press, open, and release show only that one light fill and never trigger the host's darker press state. Opening shows cached content immediately, then rebuilds running-app and usage-card state after 60 ms. Usage amounts convert between USD and CNY instead of relabeling the same number. Self-tests use an isolated preferences suite and cannot change production language or budget settings. Empty budget input restores the saved value; only an explicit `0` clears it. Settings keeps Back at the overview Settings hit target. Quota reads have an approximately 8-second deadline with child cleanup; network resources time out after 8 seconds, with a 9-second wait fallback. Partial failures stop the spinner without showing a success checkmark. Wake from sleep triggers one coalesced refresh after a 5-second grace period; real lid-close/wake behaviour is still pending hardware validation. The overview composes one to three usage cards and keeps the VPN launcher visible even when stopped; Settings uses a compact 320×250 pt layout and the budget field does not take focus by default.
