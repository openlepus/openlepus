# Firmware and recovery

For a BPI-R3, follow [installation and recovery](getting-started.md) or [run the release in QEMU](qemu.md). The [Compact A/B installer](bpi-r3-hardware.md#factory-identity-on-fresh-compact-media) uses unsigned packages. It checks the target and payload integrity. Verify the download against a trusted release record before use.

The separate ARM64 `virt` experiments below exercise installation, signed A/B updates and recovery on disposable QEMU disks with 512-byte sectors. Keep every guest isolated. Pre-boot HTTP runs on a restricted recovery network. Virtual-machine results do not qualify physical hardware or recovery after loss of an entire boot medium.

On writable Web Rescue builds, check the target and version before confirming a disk write and restart. The browser sends `X-OpenLepus-Confirm: write-and-restart` on `/install` and `/repair`. This signals intent only. Any client on the recovery link can send it, so keep the link isolated. These virtual profiles verify the signed manifest and check each block before writing it. Read-only builds reject both operations.

## Choose a boot path

On [factory TF media](tf-qualification.md), Web Rescue writes an upgrade or repair to the inactive slot. If the trial fails, the next boot selects the last confirmed system or returns to Rescue when none exists. A spare card covers loss of the boot medium. The following profiles apply to virtual disks only.

| Path | System disk | Recovery |
| --- | --- | --- |
| Direct Linux boot | Temporary settings disk | The [network lab](testing.md) boots the kernel with a read-only SquashFS disk. |
| [Direct EFI](../platform/efi/rescue/boot.mbt) | 145 MiB | A standalone application verifies and boots A/B slots, or serves Web Rescue without Linux. The application must be loaded independently of a failed system disk. |
| [Legacy EFI loader](../platform/efi/loader/boot.mbt) | 193 MiB | Linux slot R supplies recovery. Loss of that disk also loses R. |

## Boot and update rules

Both EFI loaders boot the selected slot’s read-only SquashFS root on `/dev/vda3`. A separate 64 KiB SquashFS partition (`/dev/vda4`) holds the device identity and update public key. Updates verify the kernel and root filesystem before switching slots and preserve the identity partition. For earlier development images, reinstall on fresh media with the matching loader.

The [layout](../libs/model/rescue/layout.mbt) stores the confirmed slot in sector 8 and a one-shot request in sector 9. Direct EFI flushes and reads back the cleared request before attempting an unconfirmed slot. A trial must be confirmed within 90 seconds or Linux reboots into the previous confirmed slot. This deadline is independent of the 30-second network settings trial.

Factory reset clears wired and Wi-Fi settings while retaining identity and system slots. On the direct layout, `/data` also survives reset. An unmountable data partition is reported and left untouched.

| Offset | Direct EFI | Legacy EFI |
| --- | --- | --- |
| Below 1 MiB | Partition table, boot records, identity | Partition table, boot records, identity |
| 1 MiB | 16 MiB persistent data | 16 MiB EFI system partition |
| 17 MiB | 32 MiB settings | 32 MiB settings |
| 49 and 97 MiB | 48 MiB each for A and B | 48 MiB each for A and B |
| 145 MiB | End of disk | 48 MiB Linux recovery slot |

## Reproduce the tests

Build the [guests and lab](testing.md#build-the-guests) first. The guest build includes the installed system programs. Install the Clang/LLVM, unzip, mtools, partition tools and ARM64 UEFI firmware packages used by the [system workflow](../.github/workflows/guest.yml). Set `firmware` to the external EDK II file installed on your host; Ubuntu CI uses `/usr/share/AAVMF/AAVMF_CODE.fd`. The examples were also exercised with `/usr/share/qemu/edk2-aarch64-code.fd` locally. Run these sections from the same shell:

```sh
build_dir=$(moon run tools/build.mbtx -- root)
export PATH="$build_dir/qemu/bin:$PATH"
firmware=/usr/share/AAVMF/AAVMF_CODE.fd
export OPENLEPUS_RESCUE_FIRMWARE="$firmware"
```

`rescue` now builds an independent `.efi` application by default. `--efi-only` remains an alias for existing callers. Every application has a matching `<image>.licenses` directory; distribute both together. The [EFI notice](../platform/efi/NOTICE) records license choices and retained upstream notices. Provisioned applications use mode `0600`. Notice directories contain no provisioning data.

### Read-only HTTPS Rescue in QEMU

For a private test, place a matching P-256 certificate for `rescue.local`
and its private key in `rescue-tls/cert.der` and `rescue-tls/key.der`
under the build directory. Use a separate key for each device. Keep the
directory and resulting application private. The [guest workflow](../.github/workflows/guest.yml)
creates a disposable identity and tests matching, wrong-name and untrusted
connections with an independent client.

```sh
OPENLEPUS_RESCUE_TLS=1 moon run tools/firmware.mbtx -- rescue --efi-only
```

`rescue-tls.efi` listens only on TCP 443. The [TLS adapter](../platform/efi/tls/server.c)
uses a dedicated 512 KiB arena and Mbed TLS 3.6.6 for TLS 1.2 with
ECDHE-ECDSA and AES-128-GCM. It runs over lwIP without requiring firmware
TLS services. An unusable key pair or entropy source prevents startup.
EDK II uses EFI RNG with a virtio RNG device. For the pinned BPI-R3
**emulator only**, adding `OPENLEPUS_RESCUE_QEMU_R3=1` builds
`rescue-tls-qemu_r3.efi`. Its random register layout belongs to the
emulator. Never put that application on physical media.

On a physical BPI-R3, the [Compact Rescue build](bpi-r3-hardware.md#browser-installation-on-a-personalized-compact-card)
uses the MT7986 BL31 service `MTK_SIP_TRNG_GET_RND` for both the
MoonBit runtime and TLS. The Compact U-Boot build lacks EFI RNG, and
BL31 restricts direct access to the hardware random number generator.
If the service fails, Rescue cannot start HTTPS.

The test trusts a certificate supplied offline through a separate channel.
A fresh browser needs a trusted identity before first contact. Do not
bypass a certificate warning. Address overrides in the test exercise TLS
only. This profile does not provide name discovery or installation.

Use the [firmware workflow](../.github/workflows/guest.yml) and [guest tests](../tests/e2e/host/firmware/) for the current installation, signed update, rollback and interrupted repair cases. Keep keys, provisioned applications and virtual media private. Distribute firmware with its [component notices](firmware-licenses.md).
