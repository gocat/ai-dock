# Local candidate — build 52 / 1.0.0-rc.31

- The API indicator shows OK for an HTTP 2xx response and an error for a failed request. Hover for time to first token when available.
- The slow threshold applies only to ChatGPT and Google HTTPS checks.

---

# Build 51 / 1.0.0-rc.30

- The center dot and main connectivity reading follow recent API requests from Magpie and cc-switch. Hover for the time and HTTP result. Timing reflects the first token when available.
- The app checks local activity every 30 seconds. After five minutes of inactivity ChatGPT resumes as the primary HTTPS check while the selected proxy runs. Google stays independent.
- A repeated observation of one failure counts once toward the optional sound alert.

---

# Build 50 / 1.0.0-rc.29

- The Magpie card separates the provider balance, monthly quota bar and today's usage. Hover over the bar for the provider reset time.
- Choose Off, Day, Week or Month in Settings. Each period remembers its own amount. Existing weekly budgets carry over. Off restores the actual quota on the menu bar, preferring a valid Magpie monthly window over Codex weekly quota.
- Active usage sources share one budget card. Settings align controls in one column and hide the amount when budgeting is off.

---

# Build 49 / 1.0.0-rc.28

- The round VPN launcher stays visible even when the selected app is closed. Click to open it, or choose a local app if the previous selection is unavailable. Connectivity and its separator still hide when the app stops.
- Magpie's provider balance or plan allowance is separate from the weekly budget. AI Dock matches local usage with quota cards and leaves ambiguous or failed readings unknown.
- Hover for Magpie's read or cache time when provided. Readings at least 15 minutes old show “Update due” instead of a stale amount. The time refers to Magpie, not the provider's sampling time.
- Optional labelled Magpie fields can now carry the upstream sample time, unit and shared-pool status. A fresh gateway read cannot make a stale upstream sample current. The provider must supply the data.
- Both budget sources now start on Monday at local midnight. Unpriced Magpie calls no longer produce a misleading full budget or zero total.

---

# December 15 update — build 48 / 1.0.0-rc.27

- Moved the panel's outer edge from 9 pt to 5 pt below the menu bar. Native-resolution captures now show the same 13 px gap between the status selection and panel edge as the native menu reference.
- Replaced the launcher `NSBox.separator` with a fixed 1 pt appearance-aware separator. Dark mode uses white at 14% opacity, matching the native dark-menu hairline instead of resolving to near-black over the HUD material.

---

# December 15 update — build 47 / 1.0.0-rc.26

- Fixed the status-item selection at the event source. The visible 36×24 pt light fill and its transparent click target now share one geometry definition and sit above the status-item host, so the host never receives mouse-down and cannot draw its own darker, differently sized press backdrop.
- The selection is now shown before any panel content work. Press, open, and release states all use the same 36×24 pt white 18% capsule; it stays light even when the app panel is in light appearance over a dark menu-bar backdrop.

---

# December 11 update — build 46 / 1.0.0-rc.25

- Isolated self-test preferences into `app.aidock.selftest`. Earlier tests ran inside the production bundle identifier and could leave the weekly budget changed or zero if a self-test stopped before restoring it.
- Empty budget input now restores the saved value instead of clearing it. Entering an explicit `0` still clears the budget.
- Moved the adaptive status panel to AppKit's `.hudWindow` material. The persistent top-anchored surface now tracks live light/dark appearance changes while overview and Settings replace each other in place.
- The status icon now uses one target/action toggle on every macOS version. One click opens the panel and the next closes it; launch no longer opens the panel automatically.
- Matched usage cards and launcher buttons to one adaptive neutral-gray surface. Cards retain their 10 pt rounded shape, while hover adds a 16% grayscale highlight without introducing the accent color.
- The launcher row now follows the apps that are actually running, and the panel height follows the resulting content. When the proxy is stopped, the connectivity row and separator collapse.
- Opening the panel now shows cached content immediately and defers the full app/usage rebuild by 60 ms, reducing the delay between clicking the status icon and seeing the panel.

---

# December 11 update — build 45 / 1.0.0-rc.24

- Corrected local usage amounts. cc-switch and Magpie report estimated cost in USD; the Chinese interface now converts those figures with Magpie's cached CNY rate (`~/.cache/magpie/fxrate.json`) instead of merely replacing the dollar sign with `¥`. The English interface continues to show USD.
- The shared weekly budget keeps a canonical USD value internally and converts only at display/edit time, so changing `¥` / `$` language cannot change the budget percentage. The real live Magpie total now matches its page and CLI (for example, `2.03 USD × 6.688236 ≈ ¥13.58`).
- Briefly used the macOS 27 expanded-interface API for the status item; build 46 replaced it with an explicit click toggle after runtime verification showed inconsistent closing.

---

# December 11 update — build 44 / 1.0.0-rc.23

- Removed the top pointer from the status panel. The window now sits 8 pt closer to the menu bar, leaving the same compact gap used by native menu extras.
- The status-item icon now shows a compact selection capsule in the same frame as the panel, matching native menu-bar icon-plus-background behaviour. It restores the icon-only appearance when the panel closes.

---

# December 11 update — build 43 / 1.0.0-rc.22

- Refined the status-item arrow so only its apex is rounded. The two connections to the panel body now meet it with sharp joins and no rounded shoulders.

---

# December 11 update — build 42 / 1.0.0-rc.21

- Rounded the status-item arrow apex while keeping it part of the same panel material mask.
- Usage-card fills now resolve explicitly for the current Aqua or Dark Aqua appearance, restoring the card surface in light mode while keeping the existing contrast in dark mode.

---

# December 11 update — build 41 / 1.0.0-rc.20

- Restored the status-item arrow above the custom panel.
- Replaced the material view's outline and layer corner radius with one alpha mask that combines an 18 pt rounded body and the top arrow. This removes the white edge without adding a separate arrow surface.

---

# December 11 update — build 40 / 1.0.0-rc.19

- Replaced the `NSPopover` host with a persistent, borderless, top-anchored `NSPanel` backed by one stable `NSVisualEffectView`. This follows Magpie's status-panel architecture and keeps the window and material alive across navigation.
- Overview and Settings now swap in place with the panel top fixed. The previous fade, blank frame and animated height path are gone, eliminating the control flash recorded in the previous build.
- Clicking outside closes the panel; Escape dismisses it; the key-window exception keeps the budget field editable while Settings is open.

---

# December 11 update — build 39 / 1.0.0-rc.18

- Added automatic Magpie usage through its local aggregate API, including today/7-day cost, tokens, calls, errors, and a reliable Codex-agent coverage check.
- cc-switch now aggregates all local request logs and detects Codex coverage from `app_type=codex`. Active sources that cover Codex replace the standalone Codex card; both source cards remain when both apps run.
- The dashboard now composes one to three usage cards from actual source coverage, with 8 pt between cards and above the connectivity row. Codex remains visible whenever source data is unavailable or does not cover it.
- The bottom launcher row now follows running apps: Codex, cc-switch, Magpie, and the selected proxy appear only while they are running. Four entries use a compact two-row layout; when the proxy is stopped, the ChatGPT / Google connectivity area is removed.
- The configured weekly budget is shared by every active usage source and the menu-bar arc follows their combined weekly spend. A source that covers Codex naturally includes Codex spend; missing source prices are never treated as zero.
- Settings/overview navigation keeps the popover's top edge fixed, fades the old page fully out, animates the height while content is invisible, then fades the new page in. With the proxy stopped, the overview also removes the launcher separator and keeps exactly 16 pt between buttons and usage.
- Compacted Settings to 320×250 pt so the shared-budget row uses the same 25 pt rhythm as neighboring controls and sits closer to the footer. The budget field no longer takes focus or draws a focus ring by default; clicking outside finishes editing.

---

# December 11 update — build 38 / 1.0.0-rc.17

- cc-switch usage now follows the app process automatically. The manual visibility switch is gone; the DeepSeek card, cc-switch launcher, and menu-bar source appear while cc-switch is running and collapse when it exits.
- The dashboard height now follows its content. Without cc-switch, the empty placeholder card and its unused vertical space are removed; the last usage card keeps 8 pt from the connectivity row, and Settings remains 320×292 pt for its full control set.
- Background refreshes no longer rebuild an open Settings page, so the budget field keeps its focus and insertion point. Committing a budget updates the menu bar without replacing the field.
- Codex and DeepSeek usage-card titles turn gray when their corresponding data is unavailable. The usage cards use 8 pt between them, and cost units follow the interface language (`¥` / `$`).
- The Settings threshold and weekly-budget rows now use the same vertical rhythm as the rows above them.

---

# December 11 update — build 37 / 1.0.0-rc.16

- Fixed 320×292 pt panel for both the overview and Settings. A persistent container view swaps only its child, so opening Settings cannot leave content offset to the bottom-left or add an unclickable blank band.
- With cc-switch usage enabled, the bottom row has three launchers: Codex, cc-switch, and the selected proxy app. Three-up buttons use an icon plus a short label (Codex / cc-switch / 代理 or Proxy) with no ellipsis; full names remain in tooltips and accessibility labels. Language changes re-render the proxy short label.
- cc-switch is located by app name under `/Applications` and `~/Applications`; the button only opens the app and does not change any configuration.
- The menu-bar ring follows DeepSeek weekly budget whenever cc-switch usage is enabled, and returns to Codex when it is disabled.
- Builds now embed the source commit (`AIDockCommit`), shown by `--diagnose` and in the Settings version tooltip.

---

# December 11 update — build 36 / 1.0.0-rc.15

- Optional DeepSeek usage from cc-switch: AI Dock reads `~/.cc-switch/cc-switch.db` read-only and aggregates `proxy_request_logs`, matching a DeepSeek provider name or any model name containing DeepSeek. It shows today's/week's estimated cost, tokens, requests, HTTP 402 count and last update. Credentials and `settings_config` are never selected.
- New fixed-height DeepSeek card in the panel: it shows cc-switch usage when enabled and an enable prompt when disabled. The overview and Settings are both 320×292 pt, so opening Settings no longer resizes the popover or clips the top controls.
- Menu-bar source can be Codex weekly quota or a DeepSeek weekly budget. The DeepSeek arc is your USD budget minus this week's estimated spend, resetting Monday 00:00 local time; with no budget the arc stays dashed and only the spend is shown.
- Missing database, older schema or query failure degrades to “cc-switch usage unavailable”; Codex quota and connectivity checks are unchanged.
- New self-tests cover aggregation, Monday week start, budget clamping, missing/old schema, panel sizing and bilingual budget parsing. macOS build and on-screen checks remain pending.
- Claude Code subscription quota is intentionally out of scope in this build.

---

# November 13 update — build 31 / 1.0.0-rc.10

- Slow connectivity now uses system orange in the menu bar, matching the panel swatch exactly. The icon-legend GIFs were regenerated with the same colour.
- Connectivity failures no longer open a modal alert. The menu-bar lamp, tooltip and panel are the only signal. The optional alert sound (off by default) keeps its five-failure, one-per-incident, 30-minute gate.
- Eleven self-test groups pass locally, including the new orange-lamp assertions.

Both changes modify previously shipped behaviour and were requested directly by the owner; they are not roadmap items. Unchanged: quota reads, probe targets, refresh timing, panel layout and ad-hoc signing.

---

# November 13 update — build 30 / 1.0.0-rc.9

- Wake from sleep refreshes quota and both connectivity checks once per wake burst, about 5 seconds after the notification so Wi-Fi/VPN can reconnect: a 10-second coalescing window merges duplicate notifications, and an in-flight manual refresh is never stacked on.
- The popover view tree is rebuilt only while it is on screen. A closed panel now updates just the menu-bar icon, tooltip and accessibility label instead of rebuilding every 30 seconds.
- The 30-second probe timer carries a 3-second tolerance so the system can coalesce wake-ups.
- `build.sh` clears bundle metadata before ad-hoc signing and retries, so managed or synced folders no longer fail intermittently with codesign's "resource fork … not allowed" error.
- GitHub Actions on `macos-26` now builds the app and runs the self-test on every push and pull request.

Ten self-test groups pass locally, including the new wake-coalescing and closed-panel assertions. Real lid-close/wake testing and the first CI run are still pending. This is not a final tag; the build remains ad-hoc signed.

---

# November 12 final daily update

Local build 29 / 1.0.0-rc.8 is the accepted end-of-day snapshot. The small in-app label is “AI Dock 1.0”; this source synchronization does not create a final release tag or signed installer.

- Left-aligned Settings/Back, balanced spacing, consistent toolbar rendering and stable clockwise refresh motion.
- Configurable local proxy launcher, opt-in launch at login, explicit bilingual language controls.
- Bounded refresh waits and subprocess cleanup; no VPN connection control.
- Current bilingual native-view showcases and eased, lightweight icon-guide GIFs (about 65/75 KB).
- Validation and remaining platform limitations: see VALIDATION.md.

---

# Local 1.0 candidate — 2026-11-12

`1.0.0-rc.8` / build 29. Awaiting owner review; not a final tag or release.

- Bounded quota/process and HTTPS waits; stop refresh feedback after completion or failure, preserve rotation phase across view rebuilds.
- Move quota progress upward; keep the fixed panel size.
- Same-position Settings/Back, explicit Language label, compact native controls and opt-in Launch at login.
- Select and remember a local proxy application; open only, no connection control. Fit long launcher labels on one line with full-name tooltips.
- See VALIDATION.md for tested and pending cases.

---

# AI Dock — 0.1.0 source snapshot

A small macOS menu-bar companion for Codex quota and independent connectivity checks.

- Codex weekly remaining quota and reset countdown.
- Independent ChatGPT / Google HTTPS response-time checks.
- Compact 270-degree gauge, monochrome mode and native panel controls.
- Fixed launchers, native SF Symbols toolbar with eased refresh/check crossfades, contained settings page and quit confirmation.
- Original black application icon with an optically centered silver glass ring and mint status dot.
- Sustained-failure reminders designed to avoid alerts for ordinary latency.

## Known limits

- Requires the installed ChatGPT-bundled Codex CLI at the documented path for quota reads, and the user's existing CLI login.
- Only Codex's reported weekly window is supported. No multi-account or other AI subscription quota support.
- HTTPS reachability does not establish proxy connectivity or a working Codex session.
- Reminder cooldown is in memory and resets on app restart.
- The current app ZIP is Apple silicon, locally ad-hoc signed, not notarized. Gatekeeper handling on a freshly downloaded Mac has not been tested; no security-bypass instructions are supplied.
- Real logged-out/expired-login, long-running sleep/wake and complete OS/appearance coverage remain pending.

Source license: MIT, Copyright (c) 2026 gocat. Source publication is authorized; no notarized binary is provided.

## 2026-11-11 development snapshot

- AI Dock naming, independent app packaging and retained local preferences.
- Codex weekly quota/reset countdown and separate ChatGPT/Google probes.
- Larger rounded launch buttons, compact action icons, quieter failure reminders.
- Settings moved into the same panel to eliminate overlapping menus.
- Native refresh arrow transitions to a check with an eased crossfade on success; partial failures remain distinct.
- Selected black application icon, silver ring, mint point and optical centering.
- Build/self-tests and ad-hoc signature checks passed; runtime and distribution limits remain in VALIDATION.md.
- P1 pool: investigate WorkBuddy and Doubao Work subscription usage integration; no integration claimed.
- Historical snapshot was private at that point; see the subsequent open-source update below.

## 2026-11-11 final private snapshot (local build 20)

- Compact 320×222 pt dashboard/settings, same-size navigation and return to dashboard after dismissal.
- Codex quota card with aligned remaining progress bar, percentage and reset countdown.
- Readable semantic foreground colors on translucent backgrounds and consistent native toolbar symbols.
- Native small settings switches; clear slow-status threshold wording; balanced network/button spacing.
- Updated synthetic-data light/dark previews and validation record.
- End-of-day synchronization requested by the user; repository stays private, no release published.

## Open-source preparation

- MIT license confirmed, copyright gocat.
- Selected dark showcase added with illustration disclosure; original rendered UI previews retained.
- Source-first distribution; no notarized app package or third-party brand assets bundled.

## Bilingual interface

- Added System / Simplified Chinese / English selection in Settings, with immediate updates and persistence.
- Localized status, countdowns, accessibility descriptions, settings and alerts; retained fixed popover dimensions.
- Added an English README and reduced the main README to the selected dark showcase only.

## Source installation

- Added a no-sudo source installer: environment checks, local build/self-test, user Applications installation, update backup and launch.
- Added copy-to-AI and one-line terminal installation at the top of both READMEs, with candid prerequisites and the reason for not offering a DMG yet.
- English README now uses an English localization of the selected dark v5 showcase.
