# EFI application dependencies

This inventory covers the independent applications built by `tools/firmware.mbtx rescue`. `--efi-only` remains an alias. It does not declare the repository, Linux images or external firmware free of GPL components. Filesystem modules, Linux and external firmware retain their separate licenses.

## Application boundary

The EFI linker uses `/nodefaultlib` and links selected ARM64 COFF objects, the freestanding MoonBit runtime and required MoonBit packages. It does not link U-Boot, GNU EFI libraries or CRT objects, the hosted MoonBit runtime, libc or Linux. The exported PE has no import table. Firmware supplies UEFI boot services, block I/O and SNP through protocol interfaces.

| Component | Input | Application use | License selected and retained notices |
| --- | --- | --- | --- |
| OpenLepus | Current source revision | Platform adapters, model, diagnostics, installer and UI assets | Apache-2.0; root license |
| MoonBit Core and native runtime | SDK `1.0.0-rc3+db98f2bb1-nightly`, installed by the pinned setup action | Required Core packages and `runtime.c`; both native and browser assets use Core | Apache-2.0 plus permissive upstream adaptations; `Apache-2.0.txt` and unmodified `MoonBit-Core.NOTICE` |
| GNU EFI headers | Ubuntu 26.04 `gnu-efi:arm64` (`4.0.0-1` in the qualification run), acquired through apt | UEFI ABI declarations only | Permissive BSD-style/MIT header terms; select the Linaro alternative for AArch64 bindings; retain `GNU-EFI.copyright` |
| lwIP | `77dcd25a72509eb83f72b033d219b1d40cd8eb95` | Ethernet, IPv4, ARP, TCP and timers; optional UDP services; absent from the offline fixture | BSD-3-Clause; `lwIP.COPYING`, compiled C files and public header notices in `lwIP-source-notices` |
| justjavac/http_parser | `0.1.0` | Web profiles only | MIT for original changes and Apache-2.0 for adapted uWebSockets work; `HTTP-Parser.LICENSE`, `HTTP-Parser.LICENSE-APACHE` and unmodified `HTTP-Parser.NOTICE` |
| Mbed TLS | Official `3.6.6` release archive | Unmodified `library/sha256.c` and required headers for direct boot and writable profiles | Select Apache-2.0 from `Apache-2.0 OR GPL-2.0-or-later`; retain full upstream `Mbed-TLS.LICENSE` |
| proton_rsa and proton_pki | Publisher archives `0.11.5` | Signature verification and public-key decoding in writable profiles only | Apache-2.0; retain the pinned `Proton-RSA.moon.mod`, `Proton-PKI.moon.mod` declarations and `Apache-2.0.txt` |

Archive digests and URLs are fixed in [the build tool](../tools/firmware.mbtx); SDK digests are fixed in [the setup action](../.github/actions/setup-moonbit/action.yml). Downloads and cache hits are verified before extraction. The Mbed TLS release archive has SHA-256 `8fb65fae8dcae5840f793c0a334860a411f884cc537ea290ce1c52bb64ca007a`, matching the [publisher checksum](https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-3.6.6/mbedtls-3.6.6-sha256sum.txt). The upstream [license](https://github.com/Mbed-TLS/mbedtls/blob/mbedtls-3.6.6/LICENSE) explicitly allows the Apache-2.0 choice. Retaining an upstream alternative-license text does not select its GPL option.

The HTTP parser's staged warning configuration is adjusted by the build tool; its existing upstream modification notice is retained. Mbed TLS is fetched independently of U-Boot and receives no U-Boot transform patch. The notice package retains the full Core notice and GNU EFI package copyright file, which also describe upstream files not linked by every profile. Compiler/runtime or dependency updates require this inventory and generated notices to be checked again.

## Retired U-Boot integration

The former native SHA benchmark linked GPL-only U-Boot objects into an Apache-licensed test and has been retired. The independent applications do not use those objects.

The current tree no longer contains the custom U-Boot build, media command, embedded-application patch, A/B environment or firmware hash transform. The direct EFI profile uses a standalone application for normal boot and Web Rescue. Historical commits retain their original licenses; this change does not relicense their contents. The Linux argument `OPENLEPUS_BOOT=uboot` currently identifies the direct layout and is not evidence of linked firmware code or an obligation to support historical installations. Installed Linux runtime qualification remains in [#228](https://github.com/openlepus/openlepus/issues/228).

## Standalone U-Boot Rescue for BPI-R3 QEMU

The opt-in QEMU build links the shared read-only Rescue server, its freestanding MoonBit runtime, HTTP parser and lwIP into an independent ARM64 ELF and flattens it to `rescue.bin`. It emits the dependency notices in `rescue-uboot.licenses`. The local [callback ABI](../platform/uboot/standalone_abi.h) uses BSD-2-Clause. [OpenLepus U-Boot](https://github.com/openlepus/openlepus-firmware) maintains the firmware adapter and FIP recipe separately. The application invokes that firmware through the versioned callback table at runtime. Its build uses no U-Boot objects or GNU EFI headers.

## Separately supplied system components

| Component | Actual use and source record | Distribution boundary |
| --- | --- | --- |
| ARM64 UEFI firmware | Caller-selected EDK II file for `virt`; Ubuntu CI installs `qemu-efi-aarch64` and uses `AAVMF_CODE.fd` | Separate firmware artifact. Record the exact distributor package/version and retain that distributor's component notices when supplying it. OpenLepus does not rebuild or relicense it. |
| BPI-R3 boot stages | The [OpenWrt 25.12.6 SD image](../platform/boards/bpi-r3/firmware.sha256) supplies BL2 and the FIP for the 4 GiB `--hardware` and `--tf-local` layouts. [Compact SD](#wired-tf-system-files) uses separate [pinned boot stages](../platform/boards/bpi-r3/compact.sha256). The dedicated emulator profiles use the [OpenLepus U-Boot release FIP](../platform/boards/bpi-r3/openlepus-uboot.sha256). | External firmware retains its upstream licensing, including GPL-covered U-Boot. Use the matching OpenWrt and OpenLepus U-Boot source/build records when redistributing these stages. |
| Linux and guest system programs | Kernel and package pins remain in the build tools and platform manifests | Separate system artifacts retain their own licenses and distribution obligations. Their presence does not change the license grant of OpenLepus source. Filesystem licensing is outside this remediation. |

Retain the generated `<image>.licenses` directory with the matching EFI application, including when embedding it in a BPI-R3 Rescue card. These application notices do not replace the external firmware or Linux notices and corresponding-source obligations. No public firmware release is performed by this change.

The QEMU firmware-configuration loading used by `virt` tests is independent of block storage. It is not evidence that physical hardware can recover after loss of its entire boot medium. Hardware boot firmware and recovery placement require separate qualification.

### Wired TF system files

Select the firmware record by [image recipe](../tools/image.mbtx), even
when booting a card in an emulator. In a raw [local-address TF build](bpi-r3-hardware.md#first-boot-with-local-addresses)
with [974c136](https://github.com/openlepus/openlepus/tree/974c136)
application sources, 205,204 bytes of BL2 at byte 17,408 and 1,177,284
bytes of FIP at byte 6,815,744 matched the pinned OpenWrt SD image.
Linux was 6.18.67. Record the kernel configuration, device tree, firmware
sources and changes separately for any other layout or boot-stage build.

For [Compact SD](bpi-r3-hardware.md#compact-sd), match both
[stage digests](../platform/boards/bpi-r3/compact.sha256) and retain the
[firmware notices and object inventory](https://github.com/openlepus/openlepus-firmware/blob/f1c39444f6e0e026765fed5db2fd65436752f282/boards/bpi-r3/NOTICE.md).
Follow OpenWrt's BSD-3-Clause package declaration for the pinned MediaTek
TF-A tree, including the four identified precompiled inputs. No separate
object-specific statement was located. Revisit this determination if
upstream clarifies their terms. Account for U-Boot under GPL-2.0 and
retain its corresponding source, configuration, patches and build recipes
separately. The standalone emulator FIP has a different ABI.

The [archive check](../tests/e2e/host/lab/catalog.mbt) matched nine regular
files to eight [Alpine 3.23 ARM64 packages](../platform/linux/lab.packages).
The table transcribes `.PKGINFO` for those packages. The build cache also
contains tools for other targets. Its directory listing overstates the
contents of this card.

| Package | Version | Package license field | Installed file names |
| --- | --- | --- | --- |
| musl | 1.2.5-r24 | MIT | `ld-musl-aarch64.so.1` |
| nftables | 1.1.5-r2 | GPL-2.0-or-later | `nft`, `libnftables.so.1` |
| gmp | 6.3.0-r4 | LGPL-3.0-or-later OR GPL-2.0-or-later | `libgmp.so.10` |
| jansson | 2.14.1-r0 | MIT | `libjansson.so.4` |
| libmnl | 1.0.5-r2 | LGPL-2.1-or-later | `libmnl.so.0` |
| libncursesw | 6.5_p20251123-r0 | X11 | `libncursesw.so.6` |
| libnftnl | 1.3.0-r0 | GPL-2.0-or-later | `libnftnl.so.11` |
| readline | 8.3.1-r0 | GPL-3.0-or-later | `libreadline.so.8` |

The archive also contains a libc symlink and the
[MoonNetlink notice](../third_party/moonnetlink/LICENSE). The package
fields alone do not establish a complete distribution record. Repeat the
inventory against the accepted image. Retain matching notices and source
records for boot stages, Linux, packaged files, linked runtime and
libraries, and browser assets. Keep the EFI and standalone Rescue records
separate from the direct TF build.
