# First use and recovery

English · [简体中文](getting-started_zh_CN.md)

These Linux commands follow the two hardware recordings using RC3 filenames. Without hardware, [run QEMU](qemu.md).

Use one set of [RC3 assets](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.3). For older versions, see [RC2](https://github.com/openlepus/openlepus/blob/3c6c4bfc00a6966b50899cdc02665ec295394a14/docs/getting-started.md) or [RC1 Live](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.1).

## BPI-R3 installation and repair

Download the [Rescue image](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-bpi-r3-rescue.img.gz) and [Linux package](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-bpi-r3-linux.olup). Decompress the image and keep the `.olup` file for the browser.

```sh
gzip -dk openlepus-v0.0.1-bpi-r3-rescue.img.gz
lsblk -o NAME,TRAN,RM,SIZE,MOUNTPOINTS
```

**Writing erases the card.** Keep the original and use a spare with at least 491,520 sectors of 512 bytes. Identify the reader and capacity, unmount its partitions and replace `/dev/sdX` with the whole card’s device path.

```sh
card=/dev/sdX
image=openlepus-v0.0.1-bpi-r3-rescue.img
sudo dd if="$image" of="$card" bs=4M oflag=direct conv=fsync status=progress &&
  sudo cmp -n "$(stat -c%s "$image")" "$image" "$card" && echo OK
```

Eject after `OK`. Decline formatting, resizing or moving the backup GPT. Power off the BPI-R3, record the original switches, set **SW1 A, B, C and D all high** beside the DC 12V connector and insert the card.

![BPI-R3 blue SW1 with all four white levers high](https://docs.banana-pi.org/picture/bpi-r3-jumper-all-high.png)

Photo from the [Banana Pi getting started guide](https://docs.banana-pi.org/en/BPI-R3/GettingStarted_BPI-R3).

### First visit

1. Disconnect WAN and all other clients. Connect one trusted computer directly to LAN with automatic IP and DNS. Power on and open [Web Rescue](https://rescue.local/). Management requires no login.
2. Upload the matching `.olup`, check the BPI-R3 SD target, confirm the write and choose **Install and restart**. Use only trusted release assets. The package is unsigned.
3. Let the computer renew its lease, then open [OpenLepus Router](https://router.local/).

**Certificates.** Each site generates its own certificate. No PEM download is needed. Proceed past an unknown issuer warning only on the isolated direct link at the expected address with no other errors. This skips authentication. You can compare each SHA-256 fingerprint with the serial console. Stop on a mismatch.

**Recovery.** Select Web Rescue at boot and use **Repair and restart** with the matching package. Retry interrupted writes with the same file. A failed trial falls back on reboot if a confirmed system exists. Shared settings do not roll back. Power off before restoring the original card.

## Experimental ESP32-C2 plug

For HYDIZI HY-ZGCZ008 batch 27 only. Keep it unloaded and attended on an isolated trusted network. Check [partition and Safeboot requirements](../platform/rtos/trial.md#before-a-c2-trial) and keep a compatible original application. Download the [ESP32-C2 firmware](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/openlepus-v0.0.1-esp32c2-app0.bin), set `PLUG` to the current device URL and back up settings.

```sh
PLUG='http://REPLACE-WITH-PLUG-IP'
sha256sum openlepus-v0.0.1-esp32c2-app0.bin
curl -fsS -e "$PLUG/" "$PLUG/dl" -o settings.dmp
wc -c settings.dmp
```

Compare the digest with [SHA256SUMS](https://github.com/openlepus/openlepus/releases/download/v0.0.1-rc.3/SHA256SUMS). Keep `settings.dmp` private. It contains settings only. Confirm the backup and recovery access. Enter Safeboot from the vendor upgrade page and upload the `.bin` without formatting. **This replaces the original application.** After reboot, inspect the hardware from the upstream network.

```sh
curl -fsS "$PLUG/hardware" | jq "{chip, arch, cores, cpu_hz, flash_bytes, kernel, idf}"
```

The station connects upstream and the SoftAP shares Internet access. Join `OpenLepus-Plug` with the upstream Wi-Fi password. Use automatic IP and DNS.

<details>
<summary>Optional auto-dhcp script from the recording</summary>

Skip this on a regular desktop. Use only in dedicated network and mount namespaces with wlan0 connected to the hotspot, no other DHCP client, a private tmpfs at /run and /etc/resolv.conf linked to /run/systemd/resolve/stub-resolv.conf. BusyBox obtains a lease and the hook applies the address, default route and DNS.

```sh
cat >auto-dhcp <<'EOF'
#!/bin/sh
set -eu
case "$1" in bound|renew) ;; *) exit 0 ;; esac
test "$interface" = wlan0
test "$subnet" = 255.255.255.0
test "$router" = "$serverid" && test "$dns" = "$serverid" || exit 1
for ns in net mnt; do
  init=$(readlink "/proc/1/ns/$ns")
  test "$(readlink "/proc/self/ns/$ns")" != "$init"
done
test "$(stat -f -c %T /run)" = tmpfs
ip addr replace "$ip/24" dev "$interface"
ip route replace default via "$router" dev "$interface"
printf 'nameserver %s\n' "$dns" >/run/systemd/resolve/stub-resolv.conf
printf '%s   %s\naddress   %s\ngateway   %s\nDNS       %s\nlease     %s s\n' "$interface" "$1" "$ip" "$router" "$dns" "$lease"
EOF
chmod 700 auto-dhcp
busybox udhcpc -n -q -i wlan0 -O dns -s ./auto-dhcp
```

</details>

Inspect the network and meter readings below. Substitute your interface for `wlan0`.

```sh
iw dev wlan0 link | grep SSID
cat /etc/resolv.conf
dig +short openlepus.plug A
curl -fsS http://openlepus.plug/hardware | jq "{mv, ma, mw}"
```

Open the [dashboard](http://openlepus.plug/) to view the voltage chart. The recording demonstrates Internet access with a short download.

```sh
curl -4fsS --interface wlan0 --range 0-2097151 --max-time 22 -o /dev/null \
  -w "HTTP %{http_code}   %{size_download} bytes   %{speed_download} B/s\n" \
  https://mirrors.tuna.tsinghua.edu.cn/debian/dists/stable/main/binary-amd64/Packages.xz
```

**Recovery.** Anyone with dashboard access can switch the outlet. Keep it unloaded, open [Recovery](http://openlepus.plug/recovery), choose **Restart into Safeboot** and upload the original application without formatting. Verify the version, settings, recovery access and output off before connecting a load.
