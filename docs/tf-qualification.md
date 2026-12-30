# BPI-R3 installed TF qualification

English · [简体中文](tf-qualification_zh_CN.md)

**Internal hardware qualification.** Use the Web Rescue image and Linux package from one candidate. Follow [first use](getting-started.md) to verify and install them and record results against the [release checklist](first-release.md). RC1 Live runs in RAM. Never write its FIT to a card.

To try the published files, use the [QEMU release guide](qemu.md) with loopback forwarding. The [source-based lab](showcase.md) uses a personalized disk and mDNS on an isolated link. Neither replaces hardware qualification.

> [!WARNING]
> Anyone who can reach the dashboard can administer the router without signing in. All four RJ45 LAN ports share this access under Linux. Use an isolated, trusted LAN. Keep initialized cards private. They contain the device key.

## Prepare the card

1. With power disconnected, record the original boot switches and set aside your working card. Check the board revision, SD boot positions and LAN jack against the board legend and [hardware guide](bpi-r3-hardware.md). Leave onboard storage and calibration data untouched.
2. Check actual geometry on each nominal 256MB, 8GB or 32GB target. Require at least 491,520 sectors of 512 bytes. Compare the decompressed image length and SHA-256 with the manifest.
3. Identify the expendable target by reader, device identity and capacity. Writing erases data. Disconnect other removable storage. Write all image blocks including zeros, flush and read back the entire image extent and both GPTs. Keep the backup GPT at its image offset. Skip unallocated space. Never pad or truncate the image. Stop on interruption, ambiguity or mismatch.
4. Select SD boot and insert the TF card while powered off. Leave WAN unplugged. Connect one trusted computer to the LAN jack next to WAN on the verified layout. Enable automatic IPv4 and DNS. Start trusted serial capture and power on.

## Open the dashboard

Check the client lease, gateway and DNS. Open `https://rescue.local`, verify the UART fingerprint and install the matching Linux package. Renew the lease after restart if necessary. Open `https://router.local` and independently verify the Linux certificate against UART. Stop on a missing or mismatched fingerprint. Save both fingerprints for reconnects.

Check **Network diagnostics → Build** against the package. The build label identifies the application only. First boot creates a device identity, so the initialized card will no longer match the unused image digest.

## Configure the network

Open **Wired network**, choose a LAN subnet distinct from the upstream network, check the address pool and WAN mode, then select **Try settings**. Renew the client lease and reconnect at the new address if needed. Verify the same fingerprint. Under **Wired trial**, select **Confirm and save** within 30 seconds. If access fails, wait for rollback, renew the lease and reopen the previous address.

Once LAN access works, connect a trusted upstream. Check the WAN address, gateway and DNS separately in **Network diagnostics**. Keep management isolated from WAN.

## Restart or reset

Under **Network diagnostics → Restart and factory reset**, choose **Restart device** and confirm to keep saved settings. **Factory reset** requires typing `RESET` and choosing **Erase and restart**. It clears network settings and leases while retaining device identity. Reconnect at the default address and verify the same fingerprint.

## Recover with a spare card

Power off and set the original card aside. Repeat preparation and first access with a different expendable card and WAN disconnected. Verify the **new** fingerprint from this boot. A fresh card starts with defaults and inherits no settings, keys or leases. If recovery fails, power off, restore the known-good card and original switches, and verify the original fingerprint. Never clone initialized media.
