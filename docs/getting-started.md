# First use and recovery

English · [简体中文](getting-started_zh_CN.md)

Check which files you have. The [RC2](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.2) installation set has six attachments. [RC1](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.1) has five and uses the Live steps below. Download one complete set into an empty directory. Check the hardware and source revision in `manifest.json`. Stop on any mismatch.

## Verify a download and identify the device

Run `sha256sum SHA256SUMS` in the download directory and compare the complete digest with the trusted release record. Only then run `sha256sum -c SHA256SUMS` and check for five `OK` results (four for RC1). The second check alone cannot detect someone replacing both the firmware and checksum file.

### First visit

You do not need a PEM file. Web Rescue and Linux create separate certificates, so Chrome may warn you twice, first at `https://rescue.local/` and then at `https://router.local/`.

For a fresh installation, disconnect WAN and all other clients. Connect one trusted computer directly to the board by Ethernet. Check the address. If Chrome reports an unknown issuer (`NET::ERR_CERT_AUTHORITY_INVALID`), choose **Advanced** and then **Proceed** for that address. This accepts the warning without authenticating the board. Stop if the address or error differs, the link is shared, or Chrome offers no way to continue.

For stronger verification, compare the SHA-256 fingerprint in the browser’s certificate details with the corresponding trusted serial output (3.3 V, 115200 8N1). Ignore case and colons. Stop on a mismatch.

For a locally built Compact package, see [Verify a local build](showcase.md#verify-a-local-build).

## BPI-R3 installation and repair

Use the 2 GB DDR4 board. Keep the original card and an offline backup. The following steps require a matched pair from the same build.

1. **Writing the image erases the selected card.** Decompress `openlepus-v0.0.1-bpi-r3-rescue.img.gz` and write the raw image to a spare TF card with at least 491520 sectors of 512 bytes. Verify the write. Decline formatting, resizing or moving the backup GPT, including on 8GB and 32GB cards.

   In the video, `bpi-r3-sd.img.gz` contains the Rescue boot image. Decompress it and write the image to the whole card. Keep `compact-1.olup`, the Linux package, on the computer for the Web upload. Use `SHA256SUMS` to verify the downloads. The Linux commands below use the RC2 filenames.

   ```sh
   gzip -dk openlepus-v0.0.1-bpi-r3-rescue.img.gz
   lsblk -o NAME,TRAN,RM,SIZE,MOUNTPOINTS
   ```

   Compare the output before and after inserting the card. Check the reader and capacity and unmount any mounted partitions on that card. Replace `/dev/sdX` with the whole device, never a partition. The name in the video is specific to that computer. Stop if unsure.

   ```sh
   card=/dev/sdX
   image=openlepus-v0.0.1-bpi-r3-rescue.img
   sudo dd if="$image" of="$card" bs=4M oflag=direct conv=fsync status=progress &&
     sudo cmp -n "$(stat -c%s "$image")" "$image" "$card" && echo OK
   ```

   Safely eject the card only after you see `OK`.

2. **Boot from the TF card**

   **Disconnect power** and note the original switch positions. Find the blue **SW1** beside the DC 12V connector. Set **A, B, C and D all high (↑ ↑ ↑ ↑)** as shown, then insert the prepared TF card. A and B select SD boot. D connects the SD card to the controller. Leave C as pictured.

   ![BPI-R3 blue SW1 with all four white levers high](https://docs.banana-pi.org/picture/bpi-r3-jumper-all-high.png)

   Photo from the [Banana Pi getting started guide](https://docs.banana-pi.org/en/BPI-R3/GettingStarted_BPI-R3).

3. Leave WAN disconnected and isolate the LAN. Connect one trusted computer using automatic IPv4 and DNS. Power on and open `https://rescue.local`. Anyone on this LAN can authorize writes.
4. Select `openlepus-v0.0.1-bpi-r3-linux.olup` from a trusted source. The package is unsigned. Check the BPI-R3 SD target and the version in the manifest, confirm the write and select **Install and restart**. Renew the wired lease if needed. Open `https://router.local` and follow the [first visit](#first-visit) steps again.
5. For upgrade or repair, select **Web Rescue** in the boot menu and confirm **Repair and restart** with the matching package. Resume an interrupted write with the identical file. If a trial boot hangs, power cycle to return to the last confirmed system. First installation has no previous system. Shared settings do not roll back. To return to the original system, power off and reinstall the original card.

## BPI-R3 wired Live

Use the 2 GiB board with the known-good SD boot configuration and U-Boot version listed in the release. Leave the switches and working card in place. The FIT boots in RAM. Never write it to a card.

1. Isolate all LAN ports. TFTP has no authentication and anyone with dashboard access can administer the router. Connect a trusted computer to the LAN port nearest WAN. Leave WAN unplugged for offline use.
2. Interrupt autoboot over trusted 3.3 V UART at 115200 8N1. Follow the **BPI-R3** commands in the release. Substitute the same unused board address on the host subnet in both commands. Never save the U-Boot environment.
3. Before booting, match the transferred length, CRC32 and full RAM SHA-256 to this release. Reset on any error. After boot, use automatic IPv4 and DNS. Compare the complete certificate fingerprint at `https://10.42.0.1/` with this boot’s UART output. Stop if unavailable or different.
4. Check the LAN lease and network diagnostics. Connect a trusted uplink to test routing. Confirm a network trial within 30 seconds or let it expire and reconnect using the previous settings.
5. Power cycle and allow normal autoboot to restore the original system. All Live settings are lost. Verify the original certificate and settings.

## Experimental ESP32-C2 plug

**Uploading the application overwrites the only main application.** For installation, keep the HYDIZI HY-ZGCZ008 batch 27 plug attended and unloaded. Keep management access on a trusted private network. Check every hardware, partition, Safeboot and Wi-Fi requirement in the release. Keep a private settings backup and a compatible original application verified against a trusted digest offline. Verify browser recovery access before uploading. Stop if any check is uncertain.

The [hardware recording](../assets/demo/hy-zgcz008.mp4) shows the dashboard beside a Linux terminal. In the commands, `$PLUG` is the plug’s management URL on the upstream network, including `http://` with no trailing slash. The `settings.dmp` backup contains settings only. Keep the original application for recovery. See the [recorded hardware results](../platform/rtos/trial.md#recorded-v001-hardware-run).

On the vendor upgrade page, upload `openlepus-v0.0.1-esp32c2-app0.bin`. Preserve Safeboot and the filesystem. After reboot, the [hotspot build](../platform/rtos/trial.md) runs two Wi-Fi roles together without a time limit.

- The station (STA) uses saved credentials to join the upstream Wi-Fi network.
- The access point (SoftAP) provides the `OpenLepus-Plug` hotspot for dashboard and Internet access. Setup AP requires a separate build.

Join the hotspot with the upstream Wi-Fi password. Leave IPv4 and DNS on automatic. DHCP supplies the address, gateway and DNS server. The recording uses an `auto-dhcp` script for the isolated test client. Ordinary computers and phones do not need it.

Open `http://openlepus.plug/`. Expand **DHCP server** and **DNS service** to see leases and response counts. Choose **Voltage** in the power panel to view the last 60 seconds. Sharing the password grants access to both networks. The first switch action on each page asks for confirmation. Anyone with management access can switch the outlet.

To switch back, disconnect the load, open `http://openlepus.plug/recovery` and confirm **Restart into Safeboot**. Any client with management access can do this. In Safeboot, upload the saved original application without formatting storage. Check the version, settings, recovery access and output off before reconnecting a load.

For a virtual installation, follow the separate [QEMU walkthrough](showcase.md).
