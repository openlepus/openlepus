# Try the router and smart plug in QEMU

English · [简体中文](qemu_zh_CN.md)

Choose either guest on Linux x86-64. They run independently. Use only loopback ports on a trusted computer because the dashboards have no login. Neither guest requires hardware, root access or a source build.

- [BPI-R3 router](#bpi-r3) · [Watch the recording](../assets/demo/qemu-router.mp4)
- [ESP32-C3 smart plug](#esp32-c3) · [Watch the recording](../assets/demo/qemu-plug.mp4)

## BPI-R3

Use two terminals, Bash, curl, OpenSSL, GNU coreutils, gzip and tar. Check the [emulator runtime dependencies](testing.md#install-the-bpi-r3-emulator) for your distribution. Browser installation also needs Chromium and a third terminal. The VM needs 2 GiB of RAM and free loopback ports 19443 and 20443.

Use these three releases together.

- [OpenLepus RC2](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.2) — Rescue disk and unsigned Linux package.
- [QEMU Rescue EFI](https://github.com/openlepus/emulator/releases/tag/qemu-v0.0.1-rc.2) — the virtual board uses a different source of randomness for first-boot identity. The physical EFI reports board entropy unavailable in QEMU.
- [OpenLepus Emulator v0.3.0](https://github.com/openlepus/emulator/releases/tag/v0.3.0) — includes the mt7986-router machine missing from standard QEMU.

> Use the [original Rescue image](getting-started.md#bpi-r3-installation-and-repair) for a physical BPI-R3. The commands below replace the boot component with `rescue-qemu.efi`, making the resulting `sd.img` specific to QEMU. Use a fresh private directory. Keep the disk private after boot. The dashboard has no login. Use the restricted loopback forwards below only on a trusted computer.

### 1. Prepare the virtual disk

Run once in terminal A. Stop on any error. Only this RC2 layout uses the offsets and digests below. The final padding gives QEMU a power-of-two disk size. Leave both GPTs in place.

```sh
set -eu
umask 077
mkdir rc2-lab
cd rc2-lab
router=https://github.com/openlepus/openlepus/releases/download
emulator=https://github.com/openlepus/emulator/releases/download
emu=openlepus-emulator-v0.3.0-linux-x86_64.tar.gz
efi=openlepus-qemu-rescue-v0.0.1-rc.2.tar.gz
curl -qfsSLO "$emulator/v0.3.0/$emu"
curl -qfsSLO "$emulator/qemu-v0.0.1-rc.2/$efi"
for file in SHA256SUMS openlepus-v0.0.1-bpi-r3-rescue.img.gz openlepus-v0.0.1-bpi-r3-linux.olup
do
  curl -qfsSLO "$router/v0.0.1-rc.2/$file"
done
sha256sum -c <<EOF
99bc74379fb1c5fa90ee0d28018ae277bc5b729347fd157ae364e9aecf2076ff  $emu
88cfeba19bc7a18135e750287800033800e49c806b8273f46a7586d2d72d3cea  $efi
6dde510f2d047db4dbad8bebaad5d27b786a8c9e9d4a8040cde9b61ef5229d27  SHA256SUMS
EOF
grep 'bpi-r3-' SHA256SUMS | sha256sum -c
tar xzf "$emu" --strip-components=3 openlepus-emulator-v0.3.0/build/bpi-r3/qemu-system-aarch64
tar xzf "$efi"
gzip -dc openlepus-v0.0.1-bpi-r3-rescue.img.gz >sd.img
dd if=rescue-qemu.efi of=sd.img bs=512 seek=24576 conv=notrunc status=none
echo '6cdfab62d24e2ca0cf71a02cabe8d8839061b64fc813d170158458299347ce9c  sd.img' | sha256sum -c
truncate -s 256M sd.img
```

### 2. Start Rescue and install Linux

In A, run the following command and wait for the Rescue certificate and listening address.

```sh
./qemu-system-aarch64 \
  -machine mt7986-router,flash-type=sd,ddr=ddr4,gmac0=mt7531,gmac1=none,switch-irq-gpio=66,ports=-:lan:-:-:- \
  -m 2048 -smp 4 -nodefaults -no-user-config -display none -serial stdio -monitor none \
  -nic none -drive if=sd,format=raw,file=sd.img \
  -netdev user,id=lan,restrict=on,hostfwd=tcp:127.0.0.1:19443-10.0.2.15:443
```

In B, start in the parent directory. Compare the SHA-256 fingerprint with the Rescue line in A, ignoring colons and case. Stop on a mismatch.

```sh
cd rc2-lab
openssl s_client -connect 127.0.0.1:19443 -servername rescue.local </dev/null 2>/dev/null |
  openssl x509 >rescue.pem
openssl x509 -in rescue.pem -noout -fingerprint -sha256
```

**Browser installation.** After checking the fingerprint, start Chromium in a third terminal with a temporary profile. The two name mappings apply only to this process. Use the name of your Chromium executable.

```sh
chromium --user-data-dir="$(mktemp -d)" --no-proxy-server \
  --host-resolver-rules="MAP rescue.local 127.0.0.1:19443, MAP router.local 127.0.0.1:20443" \
  https://rescue.local/en
```

Expect a certificate warning. Continue only for this local guest after matching its fingerprint. On a fresh disk, **Incomplete installation** is expected. In Web Rescue, select `openlepus-v0.0.1-bpi-r3-linux.olup`, verify the BPI-R3 SD target, confirm the write and choose **Install and restart**. Leave the browser open. When A prints `startup https` and `routing ready`, skip to step 3. The page may still be waiting because the Linux port forward is not active yet.

**Command-line alternative.** The following command confirms a write to the virtual disk. Run it in B only after verifying the fingerprint. Expect received, verified and installed. Keep A running through the reboot until Linux prints startup https and routing ready.

```sh
curl -qfsS --noproxy '*' --cacert rescue.pem --connect-to rescue.local:443:127.0.0.1:19443 \
  -H 'Origin: https://rescue.local' \
  -H 'Content-Type: application/octet-stream' \
  -H 'X-OpenLepus-Confirm: write-and-restart' \
  -H 'Expect:' \
  --data-binary @openlepus-v0.0.1-bpi-r3-linux.olup --max-time 230 https://rescue.local:443/install
```

### 3. Reach the installed router

Linux uses a different LAN subnet. Stop QEMU with Ctrl+C in A after startup, then run the following in the same directory. Reuse this command on later boots. Repeating step 1 discards the installation if you replace the disk.

```sh
./qemu-system-aarch64 \
  -machine mt7986-router,flash-type=sd,ddr=ddr4,gmac0=mt7531,gmac1=none,switch-irq-gpio=66,ports=-:lan:-:-:- \
  -m 2048 -smp 4 -nodefaults -no-user-config -display none -serial stdio -monitor none \
  -nic none -drive if=sd,format=raw,file=sd.img \
  -netdev user,id=lan,restrict=on,net=10.42.0.0/24,hostfwd=tcp:127.0.0.1:20443-10.42.0.1:443
```

In B, check the independent Linux fingerprint against the Wired device line in A. Stop if it differs.

```sh
openssl s_client -connect 127.0.0.1:20443 -servername router.local </dev/null 2>/dev/null |
  openssl x509 >router.pem
openssl x509 -in router.pem -noout -fingerprint -sha256
```

Open the [Linux dashboard](https://router.local/) in the same Chromium window. Check the new certificate fingerprint before continuing. If you installed with curl, run the Chromium command above with `https://router.local/` as its final argument. You can also check for HTTP 200 in B.

```sh
curl -qfsS --noproxy '*' --cacert router.pem --connect-to router.local:443:127.0.0.1:20443 -o /dev/null -w '%{http_code}\n' https://router.local/
```

Stop QEMU in A with Ctrl+C.

## ESP32-C3

Use [Espressif QEMU 9.2.2](https://github.com/espressif/qemu/releases/tag/esp-develop-9.2.2-20261109) and the [plug guest](https://github.com/openlepus/emulator/releases/tag/plug-qemu-v0.0.1). You need Bash, curl, GNU coreutils, tar, xz, gzip and a free local port 18184. Run these commands in a fresh terminal to download, verify and boot the guest. Stop on any error.

**For emulation only.** This ESP32-C3 image uses OpenETH for the SETUP dashboard. Use the [ESP32-C2 application](getting-started.md#experimental-esp32-c2-plug) for the physical plug. The relay is simulated. The guest cannot test ESP32-C2 Wi-Fi, Internet forwarding or line voltage.

```sh
set -eu
umask 077
mkdir plug-lab
cd plug-lab
emu=qemu-riscv32-softmmu-esp_develop_9.2.2_20261109-x86_64-linux-gnu.tar.xz
guest=openlepus-plug-qemu-esp32c3-v0.0.1.tar.gz
curl -qfsSLO "https://github.com/espressif/qemu/releases/download/esp-develop-9.2.2-20261109/$emu"
curl -qfsSLO "https://github.com/openlepus/emulator/releases/download/plug-qemu-v0.0.1/$guest"
sha256sum -c <<EOF_HASH
afa59465495295b8aa4f804768983fa30b0bbf33d0f68a047f9caa436b9164c0  $emu
bfefb78c0ab1d45693143439fcab9898278f19b349c95965e76b0098a6f9131a  $guest
EOF_HASH
tar xJf "$emu"
tar xzf "$guest"
./qemu/bin/qemu-system-riscv32 -machine esp32c3 -nographic \
  -nic user,model=open_eth,restrict=on,hostfwd=tcp:127.0.0.1:18184-:80 \
  -drive file=plug-c3.bin,if=mtd,format=raw,snapshot=on
```

Wait for `MEM ready`, then visit [http://127.0.0.1:18184/](http://127.0.0.1:18184/) on the same computer. System information should show **ESP32-C3 · QEMU**. Select **Cycle for 1 s** and watch the terminal print `GPIO 0` followed by `GPIO 1`. Turn the simulated relay off. Expand the DHCP and DNS panels to inspect the configuration. Press Ctrl+A, release, then press X to exit. Snapshot mode discards changes. To run again, enter `plug-lab` and repeat only the final QEMU command.
