# Install OpenLepus in QEMU from Chrome

English · [简体中文](showcase_zh_CN.md) · [Short recording](../assets/demo/rescue-en.gif)

Boot the emulated BPI-R3 from a disposable copy of a virtual SD card. UEFI serves [Web Rescue](https://rescue.local) before Linux starts. After installation the same tab opens the [router dashboard](https://router.local). The client uses DHCPv4 and mDNS on an isolated wire. Only the installed system also serves ordinary DNS. No WAN is needed once the inputs are ready.

Keep the wired link isolated. Any client that can reach writable Rescue can confirm a write. Rescue verifies the package signature and checks each block before writing it.

## Prepare once

Use a regular Linux account at the repository root. Follow the [toolchain](development.md#toolchain), [virtual SD prerequisites](testing.md#boot-from-a-virtual-microsd-card) and [firmware setup](firmware.md#reproduce-the-tests). Use the project's MT7986 QEMU build. Also install OpenSSL, e2fsprogs, Google Chrome Stable, NSS certutil, iproute2, BusyBox with udhcpc and nslookup, util-linux and curl. Set `OPENLEPUS_BUSYBOX` to the binary's absolute path if needed.

Keep this shell open. Stop on any error. With a prepared QEMU build, export its absolute `OPENLEPUS_BUILD_DIR` and skip this block. Keep keys, images and build outputs private. Never flash `qemu-only.img`.

```sh
umask 077
mkdir -p .local
export OPENLEPUS_BUILD_DIR="$(mktemp -d "$PWD/.local/showcase.XXXXXXXX")"
unset OPENLEPUS_SERVICES OPENLEPUS_EFI OPENLEPUS_DIRECT_EFI
moon run tools/build.mbtx -- qemu bpi-r3
moon run tools/build.mbtx -- --jobs 6 kernel bpi-r3
moon run tools/build.mbtx -- --jobs 5 arm64 device
moon run tools/image.mbtx -- device --tf-local
moon run tools/firmware.mbtx -- rescue --efi-only
moon run tools/image.mbtx -- bpi-r3 --tf-local --rescue
moon run tools/showcase.mbtx -- prepare
moon run tools/showcase.mbtx -- qemu
```

## Verify a local build

`prepare` generates a signing key and two device certificates for this lab. Rescue embeds the update public key and pins the expected manifest digest. On upload it verifies the signature and checks each block before writing. You can build this pair without the project’s private signing key.

Run these commands in the original build environment. They check the key pair, verify the manifest signature and compare the upload byte for byte with the local build.

```sh
p="$OPENLEPUS_BUILD_DIR/compact-install"
kit="$OPENLEPUS_BUILD_DIR/verification"
openssl pkey -in "$p/signing.pem" -pubout | cmp - "$kit/update.pub"
openssl dgst -sha256 -verify "$kit/update.pub" -signature "$p/sig" "$p/manifest"
cat "$p/sig" "$p/manifest" "$p/system" | cmp - "$kit/compact-1.olup"
```

Expect both `cmp` commands to finish silently and OpenSSL to print `Verified OK`. Stop on any failure. A fresh `prepare` run generates new keys. An earlier Rescue build rejects a mismatched package. Keep signing keys and personalized images private.

To identify each Web endpoint, compare its server certificate fingerprint with the corresponding certificate from the trusted build directory.

```sh
for name in rescue router; do
  openssl x509 -in "$kit/$name.pem" -noout -fingerprint -sha256
done
```

## Create a private link for each run

Define the function below in Bash. This recipe assumes unprivileged user and network namespaces, accessible `/dev/net/tun`, systemd-resolved with its service account, libnss_resolve and a regular `/etc/systemd/resolved.conf`. For manual use, provide a local X11 display with its socket in `/tmp/.X11-unix` and any Xauthority file outside `/run`. For Ubuntu CI with Avahi see the [guest workflow](../.github/workflows/guest.yml).

The function mounts private resolver settings and starts a resolver inside a fresh network namespace. Chrome trusts the two device certificates in a temporary profile. Use that browser only. Leave host networking, DNS, certificate trust and hosts files unchanged.

```sh
showcase_lab() (
  set -eu
  export OPENLEPUS_PARENT_NET="$(readlink /proc/self/ns/net)"
  uid=$(id -u systemd-resolve)
  gid=$(id -g systemd-resolve)
  unset WAYLAND_DISPLAY DBUS_SESSION_BUS_ADDRESS
  unshare -Urm --propagation private sh -ec '
    mount -t tmpfs tmpfs /run
    mkdir -p /run/systemd/resolve
    printf "[Resolve]\nMulticastDNS=yes\nLLMNR=no\nDNSSEC=no\n" >/run/resolved.conf
    mount --bind /run/resolved.conf /etc/systemd/resolved.conf
    if test -d /etc/systemd/resolved.conf.d; then
      mount -t tmpfs tmpfs /etc/systemd/resolved.conf.d
    fi
    sed "s/^hosts:.*/hosts: files resolve/" /etc/nsswitch.conf >/run/nsswitch.conf
    mount --bind /run/nsswitch.conf /etc/nsswitch.conf
    exec unshare -Un --map-user="$1" --map-group="$2" --keep-caps sh -ec "$3" lab "$4"
  ' lab "$uid" "$gid" '
    /usr/lib/systemd/systemd-resolved &
    resolver=$!
    trap "kill $resolver || true" EXIT
    moon run tools/showcase.mbtx -- "$1"
  ' "$1"
)
```

## Install by hand

Run `showcase_lab manual` in the same shell. Allow up to 15 minutes including boot. For Chinese Rescue use `OPENLEPUS_LOCALE=zh-CN showcase_lab manual`.

1. Wait for Chrome to open `https://rescue.local` (English path `/en`). Check UEFI, address `10.0.2.15` and a valid HTTPS connection. **Incomplete installation** is expected on a blank card.
2. Choose `verification/compact-1.olup` under the printed build path. Confirm the target **BPI-R3 · SD** and version **compact-1**. Stop on any mismatch.
3. Check the box to confirm the disk write and restart. Select **Install and restart** once.
4. Watch upload, writing and verification. Leave the tab open through reboot. The launcher renews the lease on the new subnet. Wait for automatic navigation to `https://router.local`.
5. Check the live network overview and LAN `10.42.0.1/24`. A disconnected WAN is expected. Wait for the wired DNS confirmation in the terminal. Close the lab Chrome window so the launcher checks the disk and stops QEMU.

## Run as an agent

Install browser dependencies before entering the namespace. The automated client selects the same file, confirms the disk write and checks the dashboard in Chrome. No display or interactive confirmation is required.

```sh
bash tools/setup/install-web.sh
moon -C tests/e2e/browser build compact --target js --deny-warn
showcase_lab exercise
```

Require exit status zero and these messages in order for either path. Report the revision, locale, last successful step and any failure without printing private files.

```text
rescue.local resolved on the wired link
router.local resolved on the wired link
Confirmed wired DNS after DHCP renewal
Verified installed payloads and confirmed boot
```

Every run starts fresh. If isolation fails, check the namespace and TUN prerequisites. If discovery fails, check the lease and private resolver. If HTTPS warns, stop and check that both certificates and the image belong to the same build. Never bypass TLS. If the browser stays on Rescue after reboot, check renewal and the second name before retrying. See [interrupted installs and fallback](bpi-r3-hardware.md#browser-installation-on-a-personalized-compact-card).

## Can discovery work without DHCP?

Yes. In a [QEMU experiment](https://github.com/openlepus/openlepus/issues/558), a Linux client automatically chose an IPv4 link-local address and reached `https://rescue.local`. The firmware used a fixed link-local address. After installation, a script retried DHCP to reach `https://router.local`. We did not verify that desktop systems make this switch unaided. Keep DHCP enabled for this walkthrough.
