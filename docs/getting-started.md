# First use and recovery

English · [简体中文](getting-started_zh_CN.md)

Choose one trial from [v0.0.1-rc.1](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.1). Download all five attachments into an empty directory. Verify the SHA-256 of `SHA256SUMS` against the release record, then run `sha256sum -c SHA256SUMS`. Check the hardware and source revision in `manifest.json`. Stop on any mismatch. Neither trial supports OTA updates.

## BPI-R3 wired Live

Use the 2 GiB board with the known-good SD boot configuration and U-Boot version listed in the release. Leave the switches and working card in place. The FIT boots in RAM. Never write it to a card.

1. Isolate all LAN ports. TFTP has no authentication and anyone with dashboard access can administer the router. Connect a trusted computer to the LAN port nearest WAN. Leave WAN unplugged for offline use.
2. Interrupt autoboot over trusted 3.3 V UART at 115200 8N1. Follow the **BPI-R3** commands in the release. Substitute the same unused board address on the host subnet in both commands. Never save the U-Boot environment.
3. Before booting, match the transferred length, CRC32 and full RAM SHA-256 to this release. Reset on any error. After boot, use automatic IPv4 and DNS. Compare the complete certificate fingerprint at `https://10.42.0.1/` with this boot’s UART output. Stop if unavailable or different.
4. Check the LAN lease and network diagnostics. Connect a trusted uplink to test routing. Confirm a network trial within 30 seconds or let it expire and reconnect using the previous settings.
5. Power cycle and allow normal autoboot to restore the original system. All Live settings are lost. Verify the original certificate and settings.

## Experimental ESP32-C2 plug

**Uploading the application overwrites the only main application.** Use an attended, unloaded HYDIZI HY-ZGCZ008 batch 27 plug on a private network. Check every hardware, partition, Safeboot and Wi-Fi requirement in the release. Keep a private settings backup and a compatible original application verified against a trusted digest offline. Verify browser recovery access before uploading. Stop if any check is uncertain.

Use the vendor browser upload for the app0 file. Join `OpenLepus-Trial` with the saved uplink password and open `http://openlepus.plug/`. Sharing the password grants access to both networks. The first switch action on each page asks for confirmation. Anyone with management access can switch the outlet.

After five minutes the device restarts into Safeboot. Restore the original application manually in the recovery browser UI. Verify the original version, settings, recovery access and output off before reconnecting a load.

For a virtual installation, follow the separate [QEMU walkthrough](showcase.md).
