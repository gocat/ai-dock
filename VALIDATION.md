# Release candidate validation

Status: source repository is public. The local 1.0 candidate is not a final release; owner acceptance remains pending. Older entries below are historical and may describe superseded implementations.

## Build 52 / 1.0.0-rc.31

All 17 self-test groups passed. An HTTP 200 fixture with a 15.3-second first token showed OK with the timing in the Chinese and English tooltips. HTTP 204 without timing also showed OK. An HTTP 429 fixture showed a rate limit and counted once across repeated checks. AppKit renders covered light and dark appearances.

## Build 51 / 1.0.0-rc.30

The 17 local self-test groups include recent API selection, first-token timing, partial and canceled records, stale data, imported cc-switch history, repeated observations and fallback. A live Magpie check selected a recent request and skipped the ChatGPT probe. AppKit fixtures covered successful API activity, HTTP 429 and 503, proxy stopped and the ChatGPT fallback. The cc-switch path used a local SQLite fixture. No live provider failure was induced.

## Build 50 / 1.0.0-rc.29

The 16 local self-test groups cover budget-period selection, legacy weekly amounts, day/week/month totals, missing prices, date ranges, monthly quota validity, and separate provider and budget bars. AppKit renders with synthetic data covered Chinese and English, light and dark appearances, one and multiple sources, and the amount row in both states. The local Magpie feed accepted a month-to-date range and supplied a matching statistics-only monthly window. Calendar rollover during actual sleep and multi-display placement still need hardware validation.

## Build 49 / 1.0.0-rc.28: persistent VPN launcher and Magpie allowance

Follow-up: 14 self-test groups pass including the optional labelled allowance format. A loopback mock of Magpie's quota response verified pinned provider selection with a shared USD balance and an upstream timestamp. Offscreen AppKit renders showed the shared-pool label alongside the budget in both languages. No real provider configuration or end-to-end upstream balance was verified.

Freshness checks cover fractional RFC 3339 timestamps with offsets, fallback to the cache time, invalid timestamps, the 15-minute boundary and suppression of expired amounts in the tooltip. A simulated 503 on the quotas endpoint left both today's and the week's usage intact.

Local build, signature verification and 13 self-test groups passed. Offscreen AppKit renders covered the round VPN launcher with the proxy stopped and running, both languages, light and dark appearances, and the four-button layout. Live Magpie accepted Monday-to-today queries and returned usage with unpriced calls and no matching allowance. A loopback fixture verified the separate balance and weekly totals with two provider keys. A live upstream balance remains unverified pending provider configuration. No VPN connection was initiated.

## Build 48 / 1.0.0-rc.27: native panel gap and translucent separator

Local `build.sh` compiled, ad-hoc signed and passed all 12 self-test groups. New assertions lock the 5 pt menu-bar gap, the appearance-aware separator colors, its fixed 296×1 pt geometry, and its absence when the proxy is stopped. The dark separator resolves to white at 14% opacity; the light separator remains black at 12% opacity.

Native-resolution verification used a 5120×2880 capture on the 2560×1440 menu-bar display. The status selection ended at row 55 and the panel's outer edge began at row 69, leaving 13 transparent pixels; the native reference capture measured the same 13 px gap. At a stable panel column, the separator rendered as two Retina pixels with RGB `92,116,145` over a `66,93,127` surface. That is exactly white at 14% opacity (`66×0.86+255×0.14≈92`, `93×0.86+255×0.14≈116`, `127×0.86+255×0.14≈145`). The native reference separator measured approximately 13–14% white. Runtime verification covered the current dark appearance; the light color is covered by the resolved-color self-test but still awaits a physical light-mode capture.

## Build 47 / 1.0.0-rc.26: one light status-item selection

Local `build.sh` compiled, ad-hoc signed and passed every self-test group. The status item keeps its custom `NSStatusItem.view`, but pointer input now goes to one transparent click target above the status-item host. The view is excluded from hit testing, so the host cannot enter its own pressed state. The visible fill and click target share one 36×24 pt geometry and fixed window levels; self-tests lock the geometry, levels, hit testing and mouse-event ownership.

Frame-by-frame screen recordings first exposed the actual defect: the host drew a darker, smaller press backdrop before the custom fill appeared, then the fill changed by a few recording pixels on release. After moving pointer input above the host, a complete close → mouse-down → open → mouse-up sequence showed one light fill appearing on the mouse-down frame, with no host backdrop and no release transition.

Native-resolution verification used 5120×2880 captures on the 2560×1440 menu-bar display. With the closed state as baseline, the held, still-held and released captures each measured the fill at exactly `72×48` pixels (`36×24 pt` at 2×). The held and released captures are pixel-identical in the status-item region (`0` changed pixels). The fill uses a fixed white 18% color instead of resolving `labelColor` through the app appearance. This was verified in the current dark menu-bar appearance; a physical light-menu-bar switch remains pending.

## Build 46 / 1.0.0-rc.25: usage, preferences and status-item interaction

Local `build.sh` compiled, ad-hoc signed and passed every self-test group. The live Magpie endpoint reported `2.1158529969999975 USD`; Magpie's cached rate `6.688236` produced `¥14.15`, matching Magpie's own CLI. The running app's menu-bar description displayed the converted spend against the displayed CNY budget while retaining the canonical USD value.

Runtime checks on macOS 27 verified one click opens the status panel and the next closes it. Settings showed `¥334.41` for the existing `50 USD` budget. Clearing the input and moving focus away restored `334.41`; the stored preference remained `50`. Self-tests now use the dedicated `app.aidock.selftest` preferences suite, and a complete build leaves the production budget unchanged.

The final panel uses `NSVisualEffectView.Material.hudWindow`. Runtime light/dark switching was exercised through AppKit appearance observation, including the usage-card surface. Window captures confirmed the 10 pt card silhouette, the button-matched neutral fill, and a visible grayscale hover overlay in both appearances. The panel is top-anchored and content-sized; overview and Settings replace each other in place. Opening first presents cached content and schedules the complete running-app/usage rebuild for 60 ms later.

## Build 45 / 1.0.0-rc.24: correct usage currency

Local `build.sh` compiled, ad-hoc signed and passed every self-test group. Live checks established that both `GET /v1/magpie/usage?period=today` and cc-switch's `total_cost_usd` values are USD. The Magpie page and `magpie usage today` CLI display CNY by multiplying with `~/.cache/magpie/fxrate.json`. The Chinese interface now performs that conversion as well, while English remains USD. The current live endpoint reported `2.0300136489999976 USD`; at the cached rate `6.688236` it renders `¥13.58`, matching Magpie's own CLI. The shared budget remains stored in USD, so localized editing and display preserve the same percentage.

## Build 44 / 1.0.0-rc.23: native status selection, no top pointer

Local `build.sh` compiled, ad-hoc signed and passed every self-test group. Screen captures confirm that the status-item icon shows a compact native-style capsule while the panel is open and returns to an icon-only state when it closes. The highlight image is updated synchronously with the window, so both appear in the same frame. The top pointer is gone, the panel keeps its fixed 320 pt body and 18 pt rounded material mask, and its top edge moved 8 pt closer to the menu bar.

## Build 43 / 1.0.0-rc.22: apex-only pointer rounding

Local `build.sh` compiled, ad-hoc signed and passed every self-test group. macOS window captures confirm that the arrow apex is visibly rounded while both arrow-to-body joins remain sharp, with no rounded feet or shoulders. The fixed body width, adaptive usage-card fill, persistent top-anchored panel and in-place page replacement are unchanged.

## Build 42 / 1.0.0-rc.21: rounded pointer and adaptive card fill

Local `build.sh` compiled, ad-hoc signed and passed every self-test group. macOS window captures in light appearance confirm that the usage-card surface is restored and the status-item arrow now has a visibly rounded apex without separating from the panel material. New assertions verify a dark translucent card tint under Aqua and a light translucent tint under Dark Aqua, both at 5.5% opacity. The existing fixed top edge and in-place page replacement are unchanged.

## Build 41 / 1.0.0-rc.20: panel arrow and mask-only outline

Local `build.sh` compiled, ad-hoc signed and passed every self-test group. The persistent panel now uses a single `NSVisualEffectView.maskImage` for the rounded body and centered status-item arrow. Window captures confirm the arrow is present in both overview and Settings, the former white outline is gone, and the fixed 320 pt body width is unchanged. The direct in-place page replacement and top-edge anchoring remain unchanged.

## Build 40 / 1.0.0-rc.19: persistent Magpie-style status panel

Local `build.sh` compiled, ad-hoc signed and passed every self-test group. The `NSPopover` host was removed; both pages now live inside one persistent top-anchored `NSPanel` with a stable `NSVisualEffectView` material host. Window-level screen recording verified that Settings → overview now performs a direct in-place replacement with no blank page, crossfade ghosting, or intermediate controls. The top edge remains fixed while the bottom edge follows the destination height. Clicking outside the panel closes it. The language menu stays open without dismissing the panel, and Escape closes the menu first and the panel on the next press. A long IME edit in the budget field remains pending final owner acceptance.

macOS does not expose a usable screen frame for the status-item button window on this system, so the custom panel derives its horizontal anchor from the menu-bar click position, with the button's accessibility frame as the keyboard/reopen fallback. Launch-time automatic opening remains enabled.

## Build 39 / 1.0.0-rc.18: Magpie, source-aware cards, transition polish

Local `build.sh` compiled and ad-hoc signed the app; every self-test group passed. New assertions cover Magpie today/7-day parsing, Codex coverage from both `agents[].id=codex` and cc-switch `app_type=codex`, one-to-three-card height calculation, both sources displayed together, source failure not hiding Codex, gray unavailable titles, card spacing, combined weekly spend, one-to-four-running-app launcher layouts, proxy-off connectivity collapse, the separator-free 16 pt launcher-to-usage gap, compact Settings row rhythm, and the non-focusing budget field. Settings and overview use fade-out, top-aligned height animation while content is transparent, then fade-in. This avoids visible control movement and two-page ghosting; Reduce Motion keeps the direct atomic switch.

Live source checks used the running local Magpie aggregate endpoint and the real cc-switch SQLite database. Earlier process-transition QA confirmed that launching cc-switch added its card, kept Magpie, and still hid the standalone Codex card because both sources reported Codex coverage; quitting cc-switch returned to the compact one-card layout. The final runtime-state check had ChatGPT and Magpie running while Clash Verge was stopped, exercising the proxy-off branch. Direct screenshot automation of the menu-bar accessory was unavailable in the final pass, so visual acceptance of the exact two-row and proxy-off renders remains pending.

The Magpie integration decodes only aggregated numeric fields and agent IDs. It does not read accounts, provider keys, request bodies, cookies, or gateway credentials. `/quotas` currently exposes WorkBuddy credits and DeepSeek balance but no Codex weekly quota, so the menu-bar arc falls back to the existing Codex quota unless a cc-switch budget is available.

Still pending: direct visual inspection of every one-to-four-button and proxy-off combination, long-duration IME editing and outside-click commit on the budget field, light/dark visual comparison of every card combination, Magpie endpoint/version compatibility beyond the currently installed build, and hardware lid-close/wake validation.

## Build 38 / 1.0.0-rc.17: automatic cc-switch visibility and adaptive overview

Local `build.sh` compiled and ad-hoc signed the app; every self-test group passed. New assertions cover the collapsed 224 pt overview root without cc-switch, the expanded 298 pt layout with the usage card, 8 pt spacing above the connectivity row and between usage cards, no placeholder card, automatic menu-bar source, localized `¥` / `$`, unavailable-title colors, and Settings refreshes that preserve the existing view and budget field.

Live macOS QA: launched and quit cc-switch while AI Dock was open. The popover resized without waiting for the 30-second network timer, and the menu-bar description switched from DeepSeek budget to Codex quota immediately. The no-usage overview was visually checked with its empty lower area removed. Settings remained at the full 320×292 pt content size.

The open Settings page previously rebuilt on every background data refresh because the guard checked the popover container instead of its child view. It now returns early when the existing Settings view is present; committing the budget updates the menu bar without replacing the text field. This removes the periodic focus/insertion-point reset that made the budget field appear locked.

Still pending: an extended real keyboard edit with the system IME, light/dark visual comparison for the adaptive height, and the separate Magpie usage integration. Magpie was confirmed to expose a local `GET /v1/magpie/usage?period=today|7d` endpoint suitable for read-only aggregation, but the product choice between replacing cc-switch data with Magpie and displaying both sources has not been made.

## Build 37 / 1.0.0-rc.16: fixed layout and cc-switch launcher

macOS CI passed on `macos-26`: `build.sh` compiled, ad-hoc signed, and every self-test group passed. New assertions cover the fixed 320×292 container, two-versus-three launcher layouts, no ellipsis in three-up titles, text width fit, a non-nil cc-switch icon, and the bilingual short label.

Actual UI QA on the owner's Mac found that the three-up proxy launcher still displayed `Clash` instead of the documented localized short label. The three-up row now uses `代理` / `Proxy`; the legacy two-up row keeps `Clash`. Added self-test assertions for both localized labels, rebuilt successfully, and verified the Chinese and English layouts with no ellipsis or clipping. Toggling cc-switch usage off restored the two-button `打开 Codex / 打开 Clash` layout and toggling it back restored the three-button row. The cc-switch button launched the installed app successfully. The owner's language and cc-switch visibility preferences were restored after testing.

Still pending: on-screen visual inspection on the owner's Mac (light/dark, Chinese/English, repeated Settings/Back navigation, actual three-button spacing); cc-switch app discovery when installed outside the two Applications folders; behavior with cc-switch closed, logging disabled, database locked, or schema upgraded; real DeepSeek 402 handling; menu-bar ring at 0% and low-budget orange/red states. No claim that cc-switch costs equal DeepSeek billing.

## Build 36 / 1.0.0-rc.15: cc-switch usage

Source-level checks passed: Swift syntax parsed without errors for both source files; the read-only SQL was exercised against the current `~/.cc-switch/cc-switch.db` (schema 31) and returned the expected DeepSeek totals; the table aggregation was cross-checked with an independent SQLite query. No credentials were selected or printed.

macOS CI passed on `macos-26` (run 48744799692): `build.sh` compiled with SQLite, ad-hoc signed the bundle, and every self-test group passed. The run also exposed and fixed an outdated Back-position assertion (now compares top-anchored screen position, since the Settings page is taller) and a missing `model` column in the fixture schema.

Self-test coverage: fixture database with two providers and five usage rows verifies today/week totals, token sums, 402 counting, ISO Monday week start, budget remaining and zero clamp, full budget with no usage, unpriced rows not treated as zero spend, missing database, older schema without `status_code`, panel height 166 → 236 when the card is shown, and bilingual budget parsing.

Still pending: on-screen visual inspection on the owner's Mac (light/dark, Chinese/English, actual text fit at the fixed 320×292 pt layout); behavior with cc-switch closed, logging disabled, database locked, or schema upgraded; real DeepSeek 402 handling; menu-bar ring at 0% and low-budget orange/red states. No claim that cc-switch costs equal DeepSeek billing.


## 2026-11-12: 1.0 candidate, build 24

Passed: review build, strict ad-hoc signature, existing quota/notification/bilingual bounds tests; new tests for an unresponsive local shell child (0.3-second deadline, cleanup under 1.5 seconds), missing CLI, invalid saved application choice without silent fallback, stopped rotation after completion, and exact Settings/Back hit-area equality. Install preflight and diff whitespace check passed.

Actual macOS UI: entered settings and returned repeatedly; language label and same-size Chinese/English layouts inspected. Login registration switched on then off, system-derived state updated; final state off. Selected Calculator as a harmless launcher fixture, observed changed name and Calculator window, and verified the choice survived app restart/update. Restored Clash Verge and System language. Actual quota timeout appeared with an available idle refresh button; refresh running disabled the button, and navigation during refresh returned to a usable overview. No VPN or network settings changed. App picker initially interrupted by host disconnection; selection was subsequently completed after reconnecting.

Found during UI QA: the large system push button still wrapped “Clash Verge” despite NSCell no-wrap flags. Build 24 explicitly fits visible titles to an 82 pt width, preserving full names in tooltips and accessibility labels. Final installed check is recorded below.

Not yet verified: actual reboot/login launch, approval-required login state, moved/uninstalled app on a real user installation, prolonged sleep/wake, Intel, other macOS versions, exact frame pacing and subjective animation smoothness. No battery-life improvement claim. All checks apply to the current Mac; no final 1.0 tag or GitHub push this round.

Completed on the current Apple silicon Mac:
- Default brand-free build, existing self-tests and strict ad-hoc signature verification.
- Clean build and self-tests from the exported allowlisted source ZIP, without local brand assets or generated protocol references.
- Source and both ZIPs scanned for matching private home paths/identifiers, credential-shaped strings and excluded branding; no matches after repackaging. This is a targeted scan, not a guarantee that every possible secret format is detectable.
- 20-point native gauge rendering on light and dark backgrounds, full/partial/zero/unknown quota and colored/monochrome failure indicators. Current geometry is a 270-degree track with a 90-degree bottom gap and 6-point center.
- Earlier installed edition: settings opening, refresh running/completed feedback, quit confirmation, actual quit and Finder relaunch. Name migration preserves settings and rejects duplicate instances.

- Latest installed edition: settings now replace dashboard content inside the same popover, with a working Back button. No separate settings menu can cover quota or probe labels. Existing 3000 ms threshold and sound setting remained intact.
- Automated checks cover settings control bounds, matching arrow/check path topology, and running/success/partial-failure refresh states.
- Native UI check observed refresh running and partial failure (Google unavailable); the partial failure was correctly labeled rather than reported as success. Continuous motion smoothness and live success morph still require owner review; screenshot automation does not measure frame pacing.
- Original application artwork updated to a black tile, optically centered silver glass 270-degree ring and mint status dot, inspected at full resolution.

Pending:
- Fresh public-bundle-identity installation and preference migration: the local UI automation did not resolve the new public identity. The same final executable was subsequently installed and verified under the existing local identity, preserving preferences.
- Real logged-out/expired-login, prolonged sleep/wake and long-running network failure coverage.
- Other macOS versions, Intel, fresh-download Gatekeeper behavior, Developer ID signing and notarization.
- Owner acceptance of neutral icons, repository owner/name, license/copyright attribution, release version and distribution format.

Do not describe the candidate as publicly released or fully cross-platform tested.

- Refresh follow-up: corrected checkmark orientation for AppKit layer coordinates, shifted glyph optical center and added cubic easing (0.55-second morph / 0.40-second settle). Native success-state render verified; subjective live motion remains for owner review.
- README images use synthetic values rendered from actual native view code; no live account screenshots uploaded. Energy review is in PERFORMANCE.md; only one process snapshot measured.

- Follow-up: rotate only an explicitly centered child symbol layer, never the AppKit-owned button layer. Verified native views at 0/90/180/270 degrees and fixed-center assertions after button relocation. Quota heading now reads 本周剩余.

- Rotation follow-up: one circular vector path with a known geometric center replaces SF Symbol bounding-box rotation. Arc radius invariance checked across a full turn. Color follows effective appearance; finish rotation before morph; reverse morph retained. Toolbar top/right and launcher bottom/side control margins are 16 pt.

- Compact quota panel: base content reduced from 352×264 to 320×222 pt. Visible launcher side/bottom spacing adjusted for native bezel insets; quota uses Codex title, right-aligned percentage and remaining progress bar.

- Settings redesign: fixed 320×222 pt matching dashboard, including optional quota metadata. Closure resets settingsOpen; reopening starts on dashboard. Monochrome center is white (hollow white if unknown), persistent failure red. Build and regression assertions passed. Installed build 14 process verified running; native UI automation returned noWindowsAvailable, so click-outside/reopen physical verification remains pending.

- Settings controls are native AppKit NSSwitch/NSSegmentedControl, not custom-painted. NSSwitch now uses small controlSize and sizeToFit rather than a guessed frame; rows vertically center labels and controls. Native rendered settings preview and bounds/self-tests passed; fixed 320×222 size retained. Installed local build 15; no GitHub push.

- Local visual refinement: setting header shares vertical center with back button; update cadence is a separated two-line gray note. Native small switches retained. Codex quota is a subtle rounded module; percent/countdown hierarchy reduced. Idle refresh arrow ends at circle top pointing along clockwise tangent. Native previews and self-tests checked; no GitHub sync.

- Local build 17: shared appearance-aware secondary text (light 0.42 / dark 0.72), increased progress/countdown spacing, balanced network/separator/launcher spacing. Network lamps shifted 3 pt right without moving values. Setting label now “超过多久算偏慢”; explanatory note explicitly distinguishes slow status from alerts. AppKit light/dark dashboard and settings renders inspected with synthetic data; build/self-tests and installed signature verification passed. Preserved installed bundle identity and preference keys. Attachment records were accessible but original screenshot downloads failed; no direct screenshot comparison or physical light/dark OS-switch test claimed. No GitHub sync.

- Build 18 contrast correction: user screenshot showed custom secondary gray disappearing against the real translucent popover, which opaque preview rendering had missed. Replaced the custom gray provider with semantic NSColor.labelColor; secondary hierarchy remains through font size/weight. Built/self-tests passed, installed preserving bundle identity/preferences, signature verified. CUA captured actual running dashboard and settings: percentage, countdown, service names and update notes visibly legible in the current light appearance. Returned to dashboard. Dark appearance not physically retested this round. No GitHub sync.

- Build 19: inset progress track to x18/width272 to match NSTextField's 2 pt visible text inset (including right-aligned percentage). Replaced overlapping open arrowhead with a compact filled triangle tangent to the circular arc; retained fixed circle center and bidirectional check-path animation. Build/self-tests and installed signature passed. Actual CUA screenshots checked dashboard alignment, idle arrow, running arrow, success check on opening, and return to idle after a manual refresh. Screenshots verify sampled states, not frame-by-frame animation smoothness. No GitHub sync.

- Build 20: replaced hand-drawn refresh arc/head with native SF Symbols arrow.clockwise; all toolbar symbols now use 14 pt regular and labelColor. Checkmark/failure are native symbols too; eased 0.28 s crossfades replace path morphing in both directions. Running rotation stays on an isolated image view; Reduce Motion respected. Build/self-tests and installed signature passed. Actual popover screenshots inspected during loading and idle for consistent contours/tint. No claim of frame-by-frame motion validation. No GitHub sync.

- Open-source preparation: MIT / 2026 gocat explicitly confirmed. Selected showcase v5 included as a JPEG export with AI-assisted illustration disclosure. Default source/app review packages rebuilt successfully; 25 allowlisted files scanned for private home paths, private-key headers, common credential formats and personal mail domains, no matches. Existing 10-commit history contained 34 unique text blobs; same targeted scan found no content matches. Historical commit metadata contained a personal email; owner subsequently authorized a local backup and anonymization before public visibility. These are targeted checks, not a guarantee against all secret formats.

- Build 21 bilingual UI: System / Simplified Chinese / English selection persists in UserDefaults and immediately re-renders labels, status, countdowns, tooltips and accessibility text. Cached quota errors re-localize without waiting for the next request. Both-language fixed-size layout and text-fit assertions pass without mutating saved preferences. English light/dark native previews inspected. Installed app tested through actual Settings selection to English, English overview and Quit/Cancel dialog, then restored System (Chinese) and overview. Main README now shows only the selected dark v5 showcase, with a brief light/dark statement; English README added.

- Publication preparation: full remote history backed up locally as a verified Git bundle. Main history rewritten with gocat GitHub noreply author/committer addresses. Bilingual source and English README are included; the Chinese README contains only the user-selected dark v5 illustration.

- Source installer: bash syntax and preflight passed. Actual local-source install and public-archive pipeline install completed in isolated temporary folders with --no-open; built app self-tests/signatures passed. Update test with a non-running fixture preserved the previous app backup; existing-running-app and missing-compiler branches refused safely with instructions. No real installed app was replaced or started during these tests. Intel and genuinely fresh Macs without developer tools remain untested.
- English showcase: imagegen text-localization edit of the exact approved dark v5 image; inspected English text, app glyphs, status dots, menu spacing and notch alignment. Original Chinese image retained. Each README displays one image in its corresponding language.

- Showcase state legend: color-mode quota examples 100%/50%/0% hold the green dot constant; connectivity examples hold the full arc constant and vary green/yellow/red. Compared the illustrated meanings against statusIcon/LampStyle. Unknown quota is described as dashed, distinct from zero; HTTPS probe boundaries retained. Chinese and English versions visually reviewed; no application behavior changed.

- Lightweight state GIF: generated with AppKit/ImageIO from flat vector geometry matching the menu gauge (270° arc, bottom gap). 14 timed frames; Chinese 21,325 bytes, English 21,901 bytes; loop enabled, key quota and network states held for readability. Reviewed full/empty/slow/unreachable frames; main showcase reverted to the approved v5 composition, with this separate animated legend beneath. App behavior unchanged.

Final installed build 24 UI check: launcher visibly reads “打开 Clash…” on one line with full accessibility name “打开 Clash Verge”; fresh manual refresh entered disabled/running and later returned to idle/enabled. Settings was dismissed using the popover Cancel action and reopening showed the overview. App remains running, System language and Clash Verge selection retained, login launch off. This confirms sampled UI states, not frame-by-frame smoothness. A physical outside-click/multiple-monitor test and real reboot remain untested.

## Build 25 / 1.0.0-rc.4 follow-up

Owner reported build 24 rotation escaped the button; earlier size-only assertion was insufficient. Rotation now applies to an owned CALayer child with explicit zero-origin 32 pt bounds, position (16,16), anchor (0.5,0.5); no AppKit view backing layer is transformed. The stronger geometry assertion passes. Actual UI screenshot sampled the arrow at a rotated angle within its toolbar position, followed by idle in the same position; no frame-pacing claim. Symbol rasterization uses effective appearance and refreshes when appearance changes; actual dark-system switching remains untested.

Settings and Back now share the far-right hit target. Language and proxy controls are side by side, with compact switch rows beneath. Both Chinese and English settings were inspected in the real popover; fixed dimensions and text-fit tests pass. System language restored. Background result updates no longer rebuild existing settings controls; explicit user preference changes still rebuild them. Default build/self-tests and installed signature pass; no GitHub push or final 1.0 tag.

## Build 26: arc-centered refresh

Owner correctly distinguished the visible arc center from the SF Symbol image bounds. Refresh now draws a 270-degree arc of radius 6.5 pt at (16,16), with a tangent arrowhead; the layer pivot uses that same point. Positive z rotation replaces the previous negative rotation for the AppKit-hosted layer. Completion symbols remain native and crossfade; other UI is unchanged. Build/self-tests/signature pass. Actual UI inspected idle and running samples and observed return to idle; the cursor partly obscured the running sample, so continuous direction/frame-pacing verification is not claimed. App remains running for owner review. No push or final release.

## Build 27: continuous toolbar regression

Unified refresh, power, gear and Back through one explicit Retina renderer, color and source-in alpha mask. The refresh arrow uses a 1.2 pt rounded stroke and a balanced, larger arrowhead stroked in one pass; avoids double-alpha buildup at its join. All use 32 pt hit targets. Source-in masking corrects a subtle alpha mismatch in the earlier symbol renderer.

Reproducible window-backed test: `python3 scripts/validate-toolbar.py --output /tmp/toolbar-qa.json` (requires macOS WindowServer access; briefly creates its own test window; does not touch accounts, preferences or network). Recorded result: [toolbar-build-27.json](docs/validation/toolbar-build-27.json).

125/125 presentation frames: clockwise in actual AppKit coordinates, center drift below 1e-13 pt and radius error below 1e-13 pt. Reparenting to a different location retained phase (max timing error 0.0245 radians), and success/failure/idle all stopped. Gear/power remained stationary. Twenty light/dark, 1x/2x symbol raster size/nonempty checks passed. Inspected a light/dark multi-angle contact sheet and the installed popup's three icons. Build, self-tests and installed signature passed.

Manual refresh clicks during final CUA verification were interrupted by noWindowsAvailable, so no new full live-refresh cycle is claimed for this build; the independent real-window continuous animation test above passed. The installed app was subsequently observed running normally with the updated toolbar. Subjective animation feel still belongs to owner acceptance; no frame-rate/energy claim and no final release or push.

## Build 29: spacing and optical sizes

Settings/Back use the same top-left hit target. The dashboard omits the app title; Settings shows subdued “AI Dock 1.0” at bottom right with the full candidate version in its tooltip. This is a display version, not a final release/tag. Both views remain 320×222 pt. Toolbar moves up 2 pt, quota card top moves down 4 pt without moving its bottom, divider moves down 4 pt; launcher side/bottom positions stay fixed.

Measured original alpha outlines were refresh 13×16 pt, gear 15×15 pt, power 14×14.5 pt. Refresh is optically scaled 0.9375 around its existing geometric center; power's resolved symbol raster is enlarged 1.0345 around the same local center. Rotation mechanism unchanged. Build/self-tests, bilingual text fits, same-hit-target assertion and signature pass. Continuous 125-frame geometry test on the optically scaled refresh passes; recorded in docs/validation/toolbar-build-29.json. The last power-only raster adjustment does not change the refresh animation.

Build 29 actual popup inspected: increased toolbar/card separation and reduced divider/launcher gap are visible; Settings shows AI Dock 1.0 at the bottom right without covering the update note. Same-position Back returned to overview; both remain the same size. Current user settings were left unchanged. App remains running; no push or release.

## Final daily source synchronization, November 12

Bilingual showcases regenerated from current native views with synthetic quota/network values; no live account data included. Each README shows its own language image plus the icon guide. GIF now has 79 frames, smoothstep quota interpolation, blended connectivity colors/labels and pauses at important states; Chinese 64,815 bytes, English 75,092 bytes. Main UI/build remains accepted build 29. No final tag or notarized binary is created by this source sync.

## Build 30: wake refresh and on-demand panel rendering

`1.0.0-rc.9` / build 30. Two pending reliability items were implemented; no layout, detection target or signing change.

- Wake: `NSWorkspace.didWakeNotification` now triggers one combined quota + ChatGPT + Google refresh about 5 seconds later, so a Wi-Fi/VPN link that is still reconnecting is not counted as a failure. `RefreshCoalescer` allows one refresh per 10-second window, so repeated notifications from a single wake collapse, and a manual refresh already in flight is never stacked on. The handler only schedules; it does not block the wake notification. The 30-second probe timer gained a 3-second tolerance.
- Hidden popover: `refreshMenu` was split into `updateStatusItem`, `finishPendingManualRefresh` and the view-building part. The view tree is rebuilt only when the popover is on screen, the settings page is open, or the caller forces it (opening the panel). Previously every 30-second result and every appearance change rebuilt it while closed.
- `build.sh`: clears Finder/file-provider metadata before ad-hoc signing and retries up to three times. In this workspace the metadata is re-added right after cleanup, which made `codesign` intermittently exit non-zero ("resource fork, Finder information, or similar detritus not allowed") and failed the build.

Verified locally: `bash build.sh` compiles, regenerates the icon, ad-hoc signs, passes `codesign --verify --deep --strict` and runs all ten self-test groups, including the new assertions `duplicate wake coalescing, closed popover never rebuilt, on-screen settings still rebuilt`. `CFBundleShortVersionString` is `1.0.0-rc.9`, `CFBundleVersion` is `30`.

Not verified: real lid-close/lid-open and long-sleep wake on hardware, wake during an in-flight manual refresh, multi-display restore, and the first GitHub Actions run (`macos-26`). No CPU or energy improvement is claimed for the rendering change; it removes redundant AppKit work, and the request count is unchanged.

## Build 31: orange slow state and no failure alert

`1.0.0-rc.10` / build 31. Two behaviour changes requested by the owner; neither was on the roadmap list.

- Slow connectivity uses `systemOrange` in the menu bar: `ProbeState.color` and `LampStyle` (case renamed `yellow` → `orange`) now share the value the panel swatch already used, and the dashboard swatch reads `current.color` instead of special-casing slow. Green (normal) and red (unreachable) are unchanged.
- `docs/images/icon-states-zh.gif` and `-en.gif` were regenerated from `Resources/GenerateStateGIF.swift` with the amber value replaced by orange; both still have 79 frames (64,620 / 74,854 bytes). One frame was extracted and inspected to confirm the orange dot and the unchanged arc.
- The modal alert in `checkProxy` remains removed. Failures update the menu-bar lamp, tooltip, accessibility label and panel. The opt-in failure sound (default off) previews when enabled and is gated at 2 consecutive failures, once per incident, 30-minute minimum, rearmed after 3 successes.

Verified: `bash build.sh` compiles, signs, verifies and passes 11 self-test groups, including the new assertions that the slow lamp resolves to `.orange` and that the slow `ProbeState` colour equals `NSColor.systemOrange` while normal stays green.

Not verified on hardware: the perceived menu-bar appearance of orange in light and dark menu bars, and how "no alert, optional sound" feels during a real outage. No Apple-silicon-only or Intel coverage was added.

Installer follow-up: `bash build.sh` now ad-hoc signs a copy of the bundle in `TMPDIR` and copies the finished bundle back, and `install.sh` verifies the staged copy instead of the source copy. This folder is inside a file-provider domain (iCloud-style) that re-adds Finder metadata asynchronously, so signing or verifying the repository copy intermittently failed with codesign's "resource fork … not allowed". The installed copy was verified after clearing metadata in the staging directory. Local install into `/Applications` replaced build 29 with build 31 and kept the previous bundle at `/Applications/.ai-dock-backup.WkK9ZW/AI Dock.app`; the app launched and has stayed running. Screen capture is unavailable in this session, so the live menu-bar colour was not visually confirmed.

### Install receipt · 2026-11-13

- Host: this development Mac, macOS 27.0.1 (26A434), Apple silicon, Swift 6.4.2, Python 3.14.10.
- `AI_DOCK_INSTALL_DIR=/Applications bash install.sh --no-open` replaced build 29 (`1.0.0-rc.8`) with build 31 (`1.0.0-rc.10`). The previous bundle is kept at `/Applications/.ai-dock-backup.WkK9ZW/AI Dock.app`, and the `~/Applications/Codex Companion.app` symlink still resolves to the replacement. Preferences were not touched (same bundle identifier).
- The installer ran its own build and eleven self-test groups, verified the staged bundle after clearing provider metadata, then swapped the bundle.
- Launched with `open`: the process stayed up with a stable RSS, and no new crash report was written to `~/Library/Logs/DiagnosticReports`.
- Still owner-verified only: how orange reads in a light and dark menu bar, and that a real outage produces no modal alert. Screen capture is unavailable in this session, so the live menu bar was not screenshotted. Manual steps are listed in README under 构建与验证 / "Check an installed build".

## 2026-11-13 — build 34 launcher and monochrome fixes

- Build and existing self-tests passed; installed candidate 1.0.0-rc.13 / build 34.
- Monochrome lamp maps normal/slow/failed to white/opaque gray/red, unknown to hollow, at fixed size.
- Bundled monochrome Codex and Clash assets with their source SVGs and separate license texts. Other proxy apps retain a shield; Clash uses compact Chinese and English labels.
- Reproduced CoreSVG corruption of compressed arc parameters with AppKit, then expanded path parameters and visually verified the corrected AppKit raster. Installed SVG matches the corrected source.
- Owner confirmed the final icon displays correctly. Automated live menu UI access remained unavailable.

## 2026-11-18 — build 35 status transition and sound feedback

- Build and existing self-tests pass for `1.0.0-rc.14` / build 35.
- Added bounded 60 fps lamp transition frames: 0.36 s smooth color interpolation on state changes; color mode adds one 0.28 s red opacity pulse, while monochrome never flashes. Stable states do not schedule frames. Reduce Motion bypasses animation.
- Added assertions for flash eligibility, easing midpoint, pulse midpoint, and the revised two-failure sound gate.
- Enabling the sound preference now plays the same macOS alert sound immediately. Real failures trigger once after 2 consecutive ChatGPT probe failures; 3 successes rearm it and the 30-minute minimum interval remains.
- Installed build 35 over build 34 with the installer backup preserved. In the live settings UI, toggled “故障提示音” off and back on; the switch returned to enabled and the immediate `NSSound.beep()` preview path executed, then the UI returned to the overview. Acoustic volume cannot be machine-observed and still depends on macOS alert volume. Live transition timing still requires owner visual verification against the current menu-bar background.
