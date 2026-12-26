# First wired release review

OpenLepus v0.0.1 targets the [Compact SD](bpi-r3-hardware.md#compact-sd) wired image for BPI-R3 on fresh TF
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
| 9 · Spare-card recovery | Follow the [spare-card recovery guide](getting-started.md#recover-with-a-spare-card) on the physical board and regain verified offline management. | [H1](https://github.com/openlepus/openlepus/issues/13) |
| 10 · Delivery | Inspect the actual archive, hard links, role ownership and dependencies. Exclude credentials, lab hooks, dnsmasq and interactive Shell. Verify checksums, source, [component notices](firmware-licenses.md#wired-tf-system-files) and tested English and Simplified Chinese first-use and recovery instructions. | F25, F27, F28 · [REL2](https://github.com/openlepus/openlepus/issues/379) |

## Physical verification and release blockers

Complete archive and guest checks first. Preserve a known-good return path and use two expendable cards for identity and recovery checks. Group power cycles, cable changes and serial fingerprint checks into one attended session. Stop if the target, readback or return path is uncertain.

Block release for lost access, unexpected state loss, unsafe writes, leaked credentials, false success, failed rollback or unrecoverable boot (P0). Missing evidence for any required outcome stays open (P1). Record sanitized results and repeat affected checks after fixes. Publication requires a separate maintainer decision.

See [platform limits](platforms.md) for excluded features and [release tracking](https://github.com/openlepus/openlepus/issues/379) for follow-up work.
