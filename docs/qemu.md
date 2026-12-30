# Run OpenLepus Router RC2 in QEMU

English · [简体中文](qemu_zh_CN.md)

Use Linux x86-64, two terminals, Bash, curl, OpenSSL, GNU coreutils, gzip and tar. The VM needs 2 GiB of RAM and free loopback ports 19443 and 20443. No board, root access or MoonBit build is needed.

Use these three releases together.

- [OpenLepus RC2](https://github.com/openlepus/openlepus/releases/tag/v0.0.1-rc.2) — Rescue disk and unsigned Linux package.
- [QEMU Rescue EFI](https://github.com/openlepus/emulator/releases/tag/qemu-v0.0.1-rc.2) — the virtual board uses a different source of randomness for first-boot identity. The physical EFI reports board entropy unavailable in QEMU.
- [OpenLepus Emulator v0.3.0](https://github.com/openlepus/emulator/releases/tag/v0.3.0) — includes the mt7986-router machine missing from standard QEMU.

> Never write the virtual EFI or disk to hardware. Use a fresh private directory. Keep the disk private after boot. The dashboard has no login. Use the restricted loopback forwards below only on a trusted computer.

## 1. Prepare the virtual disk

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

## 2. Start Rescue and install Linux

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

The following command confirms a write to the virtual disk. Run it in B only after verifying the fingerprint. Expect received, verified and installed. Keep A running through the reboot until Linux prints startup https and routing ready.

```sh
curl -qfsS --noproxy '*' --cacert rescue.pem --connect-to rescue.local:443:127.0.0.1:19443 \
  -H 'Origin: https://rescue.local' \
  -H 'Content-Type: application/octet-stream' \
  -H 'X-OpenLepus-Confirm: write-and-restart' \
  -H 'Expect:' \
  --data-binary @openlepus-v0.0.1-bpi-r3-linux.olup --max-time 230 https://rescue.local:443/install
```

## 3. Reach the installed router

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

Check for HTTP 200 in B. To browse the dashboard, open [the local forward](https://127.0.0.1:20443/) in a temporary browser profile. The certificate names router.local. Check its fingerprint before accepting any local exception. Never disable browser-wide certificate checks.

```sh
curl -qfsS --noproxy '*' --cacert router.pem --connect-to router.local:443:127.0.0.1:20443 -o /dev/null -w '%{http_code}\n' https://router.local/
```

Stop QEMU in A with Ctrl+C. For DHCP, mDNS and the full browser workflow, use the [isolated source-build lab](showcase.md).
