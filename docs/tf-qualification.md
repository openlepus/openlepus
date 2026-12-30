# BPI-R3 installed TF qualification

English · [简体中文](tf-qualification_zh_CN.md)

**Internal hardware qualification only.** Use a separately verified [generic wired TF image](bpi-r3-hardware.md#first-boot-with-local-addresses) and matching media manifest for boards without verified factory Ethernet addresses. The [public Live trial](getting-started.md) runs in RAM. Never write its FIT to a card. See the [release checklist](first-release.md).

To try the installation in a VM, follow the [QEMU walkthrough](showcase.md). It uses a separate personalized image and certificates. Both `rescue.local` and `router.local` resolve over mDNS.

> [!WARNING]
> Anyone who can reach the dashboard can administer the router without signing in. All four RJ45 LAN ports share this access under Linux. Use an isolated, trusted LAN. Keep initialized cards private. They contain the device key.

## Prepare the card

1. With power disconnected, record the original boot switches and set aside your working card. Check the board revision, SD boot positions and LAN jack against the board legend and [hardware guide](bpi-r3-hardware.md). Leave onboard storage and calibration data untouched.
2. Match the image profile and exact card capacity to the manifest. For a 256MB TF card, verify that it has exactly 491,520 sectors of 512 bytes each as required by the [Compact layout](bpi-r3-hardware.md#compact-sd). Check the archive checksum, decompress the disk image and verify its full length and SHA-256.
3. Identify an expendable card by reader, device identity and capacity. Writing erases it. Disconnect other removable media. Write the entire image without skipping zero blocks, flush and verify a full readback and both GPT copies before first boot. Stop on interruption, uncertainty or mismatch. Never pad or truncate the image.
4. Select SD boot and insert the TF card while powered off. Leave WAN unplugged. Connect one trusted computer to the LAN jack next to WAN on the verified layout. Enable automatic IPv4 and DNS. Start trusted serial capture and power on.

## Open the dashboard

Check that the computer received a lease, gateway and DNS. Open `https://10.42.0.1/` in a browser with JavaScript module support. Compare the complete SHA-256 certificate fingerprint with trusted serial output before continuing. Stop if verification fails or is unavailable. Save the fingerprint for reconnects.

Check **Network diagnostics → Build** against the package. The build label identifies the application only. First boot creates a device identity, so the initialized card will no longer match the unused image digest.

## Configure the network

Open **Wired network**, choose a LAN subnet distinct from the upstream network, check the address pool and WAN mode, then select **Try settings**. Renew the client lease and reconnect at the new address if needed. Verify the same fingerprint. Under **Wired trial**, select **Confirm and save** within 30 seconds. If access fails, wait for rollback, renew the lease and reopen the previous address.

Once LAN access works, connect a trusted upstream. Check the WAN address, gateway and DNS separately in **Network diagnostics**. Keep management isolated from WAN.

## Restart or reset

Under **Network diagnostics → Restart and factory reset**, choose **Restart device** and confirm to keep saved settings. **Factory reset** requires typing `RESET` and choosing **Erase and restart**. It clears network settings and leases while retaining device identity. Reconnect at the default address and verify the same fingerprint.

## Recover with a spare card

Power off and set the original card aside. Repeat preparation and first access with a different expendable card and WAN disconnected. Verify the **new** fingerprint from this boot. A fresh card starts with defaults and inherits no settings, keys or leases. If recovery fails, power off, restore the known-good card and original switches, and verify the original fingerprint. Never clone initialized media.
