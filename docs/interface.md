# Web interface guidelines

The local browser is the operator's console, including before Linux starts. On a phone, an operator should be able to check the network, try a change and recover access with one hand. The same tasks must work with a keyboard on a wide screen.

## Static UI compilation

The [Linux page builder](../apps/manager/build_pages/main.mbt) lowers the English and Simplified Chinese trees for Linux profiles together. Keep the [HTML nodes](../libs/web/pages/html.mbt) and [typed styles](../libs/web/pages/style.mbt) intact until this pass. The renderer emits the HTML, a single stylesheet and the existing packaging lists. Host pages stay outside device manifests. Rescue embeds the selected stylesheet in its fixed response.

The [ESP page builder](../apps/manager/build_plug/main.mbt) composes its own [dashboard](../libs/web/pages/plug.mbt) with the same layout, traffic, port, lease and system information components. Add optional panels and styles at the consuming entry point. Keep their browser bindings, backend operations and hardware drivers in the corresponding target. For example, only the plug selects the [power panel](../libs/web/pages/power.mbt), its first-action confirmation dialog and relay controller. Test each application against its own capabilities. Test reusable components independently of the applications that consume them.

Use the [shared design primitives](../libs/web/pages/page.mbt) with bindings such as `Inline(@design.icon_control)`. Reuse one style object when other nodes or responsive selectors refer to it. The renderer lowers both locales through a shared style registry. Keep IDs, accessible relationships and public hooks stable.

The browser selects prepared templates, clones rows and binds text, form values, accessibility attributes and SVG geometry. Chart coordinates are numeric data attributes consumed by static CSS. Do not parse markup from live data, mutate stylesheets or write inline styles. Keep drafts local through projection changes. Use [panel fields](../libs/web/panels/) for selectors shared by the page and JS client.

## Service changes

Check actual device behavior first. Compare live values with an independent observation. Distinguish missing readings from zero, stale data from current state, and command acceptance from completion. Reconnect from a snapshot and check that the browser never resends a change.

Use the existing views for basic readings and outcomes. Keep setup, trial confirmation and recovery accessible. Review navigation, mobile adaptation, charts and interaction together in a dedicated design pass. Keep the layout criteria below as design targets.

## Information hierarchy

1. **Network first.** Lead with the freshness of the management feed, WAN download and upload rates, gateway response and local management address. Label the observation precisely. A gateway reply says nothing about public internet access.
2. **Show the evidence.** Keep the gateway target and observation age next to the reachability result. Show wireless readiness, source and age independently of the editor. Separate current associations from wired DHCP leases. A lease can outlast its connection. Pair a device name with its address and put the MAC and lease lifetime on the second line. Limit the initial list and provide an in-place disclosure for the rest.
3. **Progressive disclosure.** Keep the current SSID, address pool and system version readable with editors closed. Open an editor on request or when the device needs confirmation. Show hardware, kernel, uptime and current memory use together. Label Linux system memory and the ESP-IDF heap separately. Show a dash for unavailable readings. Keep memory history available to explicit monitoring views. A read-only host with no network controller can lead with its own telemetry.
4. **Recovery.** Lead with the disk state and available action. Keep read-only diagnostics usable independently of the installer. Distinguish the browser's upload from bytes written by the device.

## Layout and visual language

The [page renderer](../libs/web/pages/cards.mbt) composes tasks. A `Card` names an independently mountable component. Its rendering can be a row, plot, list or editor. Use alignment, typography and thin separators to group content. Reserve elevation for temporary surfaces such as dialogs.

| Element | Rule |
| --- | --- |
| Compact layout | Through 800 CSS px, use one reading column with a single 12 px inset per edge. Apply it at the page boundary. Let headers, sections, plots and forms share that edge. Pair WAN and LAN, aligning their addresses even when one label wraps. |
| Wide layout | Keep traffic, interfaces and leases together. Place device information and actions alongside them. Preserve reading order within each task. |
| Type | Use the local system font, tabular numerals for changing values, 14–16 px body text, at least 12 px for secondary readings and 16 px for text inputs. Keep units beside values. |
| Color | Use the [dashboard color variables](../libs/web/pages/style.mbt) in both themes. Blue marks actions and download, teal marks upload. Use a solid and a dashed trace, direction labels and arrows. Pair status colors with text. |
| Theme | Follow the device's light or dark setting from the first paint. Remember an explicit dashboard choice in the browser. Rescue follows the device setting. |
| Touch and keyboard | Aim for 44 × 44 CSS px targets. Include the label in a checkbox's hit area. Use native controls, visible focus and a clear path back from a dialog. Keep focused controls clear of the sticky status area. |
| Accessible names | Start with the visible action. For repeated controls, include the section heading and keep the name in sync when the action changes. |
| Writing direction | Follow the locale's direction for navigation. Use logical spacing and let labels wrap. Isolate user-supplied names from surrounding text. Keep IP and MAC addresses left-to-right. |
| Motion | Let data changes carry the signal. Avoid blinking indicators, simulated traffic and animated counters. An explicit tap may bring a clipped editor into view. A push must never move the viewport. Honor reduced motion. |

## Live interaction

Use one subscription per page. Keep the observed device state, local draft and chart inspection independent.

| Event | What the operator sees |
| --- | --- |
| First observation | Show a placeholder until a measurement exists. A zero rate means a measured idle interval. |
| Expired observation | Label the last reading and its age. Clear current station identities. Keep the live feed, counters and eligible controls available. Distinguish a failed station query from a successful empty list. |
| Routine update | Patch only changed fields. Keep focus, selection, scroll position and unrelated drafts stable. Keep ticking values out of live announcements. |
| Inspect traffic | A tap or arrow key holds a bounded window. Home and End move to its endpoints. Escape or Resume live returns to the newest data. Vertical gestures still scroll. Other components and device timers keep running. |
| Trial | Show a persistent link with the remaining time for each pending change. It leads to the confirmation control. Only the operator submits, and only the device confirms or restores settings. |
| Lost connection | Mark the last observation stale, keep the last update time visible, mute positive indicators and disable writes. Reconnect from a snapshot. Leave gaps in history and never replay an action. |
| Controller unavailable | Keep the connection status and live counters visible. Label the last controller readings, disable changes and keep the original trial countdown. Wait for a complete snapshot before restoring controls. |
| Firmware write | Surface the actual device stage and progress to all observers, even with the editor closed. Keep incompatible actions unavailable. |

## Review a change

- Check widths of 320, 390 and 800 CSS px and a desktop width in both themes. Sample [resource use, expansion and text direction](i18n.md#acceptance-criteria) where the layout depends on them. Keep addresses and actions fully visible without horizontal scrolling or nested page insets.
- Try a touch gesture, keyboard navigation, a long lease list, a missing observation and a change in another tab while editing. Disconnect and reconnect during a trial. Verify the deadline on the device.
- Test generated assets offline in [Chrome](development.md#browser-checks) and verify affected paths on [isolated guests](testing.md). Keep Rescue within its [individual response budget](../apps/manager/rescue_pages/main.mbt).

[ASUS Router](https://www.asus.com/content/asus-router-app/) illustrates the network-first overview. [GL.iNet](https://docs.gl-inet.com/router/en/4/interface_guide/clients/) groups device identity and traffic for comparison. Follow W3C guidance for [disclosures](https://www.w3.org/WAI/ARIA/apg/patterns/disclosure/), [status messages](https://www.w3.org/WAI/WCAG22/Understanding/status-messages.html) and [pausing live displays](https://www.w3.org/WAI/WCAG22/Understanding/pause-stop-hide.html). The 44 px touch target is an OpenLepus design choice.
