# First wired release review

OpenLepus 0.0.1 targets the production BPI-R3 wired image on fresh TF
media. Use the generic [local-address profile](bpi-r3-hardware.md#first-boot-with-local-addresses)
on a board without verified factory addresses. The provisioned image
contains a private key and must stay private. Use an isolated trusted LAN.
Anyone who can reach the dashboard can administer the device.

## First-use checklist

These ten outcomes define acceptance. The F numbers refer to the
[original inventory](https://github.com/openlepus/openlepus/blob/b2dfbbc/docs/first-release.md).
Record the reviewed source, image digest, hardware profile, independent
observations and limits for each outcome. A shared run can cover several
rows. This checklist does not certify a build.

| Check | Required result | Tracking |
| --- | --- | --- |
| 1 · Cold boot | At least two consecutive unattended physical cold starts pass on supported media. Verify geometry, stable wired port identities and unchanged onboard media. | F01 · [SD1](https://github.com/openlepus/openlepus/issues/328), [H1](https://github.com/openlepus/openlepus/issues/13) |
| 2 · Identity | Two different fresh physical cards generate distinct persistent device IDs and TLS keys offline. Reject corrupt established identity. | F03 · [REL1](https://github.com/openlepus/openlepus/issues/442) |
| 3 · Offline access | With no WAN, synchronized clock or prior setup, a wired peer gets a lease and opens LAN HTTPS on port 443 without login. Match the complete certificate fingerprint against trusted UART output. | F02, F04 · [WEB1](https://github.com/openlepus/openlepus/issues/393) |
| 4 · Isolation | An independent WAN peer cannot reach management pages or APIs while LAN access works. Retain origin and operation checks. | F02, F08 · WEB1 |
| 5 · Routing | Independent peers confirm DHCP acquisition and renewal, offline lease names, upstream DNS and translated traffic with the dashboard closed. | F07–F10 · [First boot](https://github.com/openlepus/openlepus/issues/151) |
| 6 · WAN recovery | Withdraw stale WAN state on link loss. Keep local service available and recover upstream DNS and forwarding after reconnect without operator repair. | F07–F10 · H1 |
| 7 · Network changes | Reject conflicting settings. Reconnect and confirm a valid LAN change. Let a second trial expire with the page closed and verify automatic return to the confirmed network. | F05, F06, F12 · H1 |
| 8 · Restart and reset | Web restart retains confirmed settings and eligible leases. Factory reset clears both and restores offline setup. Both preserve identity and protected media. Refuse unsupported upload and confirmation even with a valid origin. | F09, F18, F19 · [REL-TF](https://github.com/openlepus/openlepus/issues/329) |
| 9 · Spare-card recovery | Demonstrate the computer-assisted recovery below on the physical board and regain verified offline management. | [H1](https://github.com/openlepus/openlepus/issues/13) |
| 10 · Delivery | Inspect the actual archive, hard links, role ownership and dependencies. Exclude credentials, lab hooks, BusyBox, dnsmasq and interactive Shell. Verify checksums, source, [component notices](firmware-licenses.md#wired-tf-system-files) and tested English and Simplified Chinese first-use and recovery instructions. | F25, F27, F28 · [REL2](https://github.com/openlepus/openlepus/issues/379) |

## One physical session

1. **Prepare unattended.** Reuse matching client, browser, guest and physical
   records. Compare candidate inputs and rerun affected checks. Automate
   archive inspection, isolated guest tests and evidence collection. Prepare
   one list of unresolved physical steps, two designated fresh cards, a
   verified image, a reader, trusted serial capture and isolated peers.
   Preserve a known-good return path. Resolve missing prerequisites before
   asking for bench time.
2. **Batch hands-on work.** Use one attended window for target identification,
   card changes, power removal, fingerprint checks and any unavoidable cable
   moves. Run peer probes and browser checks between those steps. Use the
   second identity check for spare-card recovery too. Skip steps already
   demonstrated on matching artifacts.
3. **Review unattended.** Compare traces, client observations and package
   contents against the ten rows. Retain sanitized results and group any
   remaining physical exceptions into one request. Fix and repeat affected
   checks only. Publication remains a separate maintainer decision.

## Spare-card recovery

Keep the working card untouched. With the board powered off, set it aside.
On a computer, verify the generic image checksum and positively identify
the **expendable spare** before writing it. Verify the readback before
booting. Follow the [board guide](bpi-r3-hardware.md) for the supported
layout. Boot the spare without WAN, match its new fingerprint and regain
HTTPS access. A fresh image starts with new identity and default settings.
It does not recover the old card's keys, settings or leases. Never clone
initialized media or write onboard storage. Stop if the target, readback
or return path is uncertain.

## Release blockers

Stop for lost access or unexpected state loss, unsafe writes, leaked
credentials, false success, failed network rollback or unrecoverable boot
(P0). Missing evidence for a required outcome stays open (P1). Fix UI
failures that prevent a required operation. Keep existing regression tests.

## Follow-up work

The following work remains tracked beyond 0.0.1. Existing guest results
retain their original target boundaries.

- F11 and F13–F14 retain current regressions. Continue [extended DNS load studies](https://github.com/openlepus/openlepus/issues/134), reconnect and observation qualification separately.
- F15–F17 retain [diagnostic parity](https://github.com/openlepus/openlepus/issues/17), [optional UART](https://github.com/openlepus/openlepus/issues/222) and [scoped restart qualification](https://github.com/openlepus/openlepus/issues/225) for later work.
- F20–F22 defer [independent physical Web Rescue and interrupted installation retry](https://github.com/openlepus/openlepus/issues/14) and [expanded media diagnostics](https://github.com/openlepus/openlepus/issues/238). Preserve all write safeguards. F19 keeps upgrades, slot repair and migration deferred.
- F23 defers [NTP reporting](https://github.com/openlepus/openlepus/issues/176). F24 stays simulated. F26 defers the [full interface review](https://github.com/openlepus/openlepus/issues/332). F27 retains [virtual installed profiles](https://github.com/openlepus/openlepus/issues/228) as separate regression coverage.
