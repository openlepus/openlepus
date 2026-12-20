# EFI application dependencies

This inventory covers the independent applications built by `tools/firmware.mbtx rescue --efi-only`. It does not declare the repository, Linux images or external firmware free of GPL components. Filesystem modules, Linux and external firmware retain their separate licenses.

## Application boundary

The EFI linker uses `/nodefaultlib` and links selected ARM64 COFF objects, the freestanding MoonBit runtime and required MoonBit packages. It does not link U-Boot, GNU EFI libraries or CRT objects, the hosted MoonBit runtime, libc or Linux. The exported PE has no import table. Firmware supplies UEFI boot services, block I/O and SNP through protocol interfaces.

| Component | Pinned input | Application use | License selected and retained notices |
| --- | --- | --- | --- |
| OpenLepus | Current source revision | Platform adapters, model, diagnostics, installer and UI assets | Apache-2.0; root license |
| MoonBit Core and native runtime | SDK `1.0.0-rc2+5c9cb3262-nightly`, installed by the pinned setup action | Required Core packages and `runtime.c`; both native and browser assets use Core | Apache-2.0 plus permissive upstream adaptations; `Apache-2.0.txt` and unmodified `MoonBit-Core.NOTICE` |
| GNU EFI headers | Debian `gnu-efi_3.0.18-1+deb13u1_arm64.deb` | UEFI ABI declarations only | Permissive BSD-style/MIT header terms; select the Linaro alternative for AArch64 bindings; retain `GNU-EFI.copyright` |
| lwIP | `77dcd25a72509eb83f72b033d219b1d40cd8eb95` | Ethernet, IPv4, ARP, TCP and timers; optional UDP services; absent from the offline fixture | BSD-3-Clause; `lwIP.COPYING`, compiled C files and public header notices in `lwIP-source-notices` |
| justjavac/http_parser | `0.1.0` | Web profiles only | MIT for original changes and Apache-2.0 for adapted uWebSockets work; `HTTP-Parser.LICENSE`, `HTTP-Parser.LICENSE-APACHE` and unmodified `HTTP-Parser.NOTICE` |
| Mbed TLS | Official `3.6.6` release archive | Unmodified `library/sha256.c` and required headers for direct boot and writable profiles | Select Apache-2.0 from `Apache-2.0 OR GPL-2.0-or-later`; retain full upstream `Mbed-TLS.LICENSE` |
| proton_rsa and proton_pki | Publisher archives `0.11.5` | Signature verification and public-key decoding in writable profiles only | Apache-2.0; retain the pinned `Proton-RSA.moon.mod`, `Proton-PKI.moon.mod` declarations and `Apache-2.0.txt` |

Archive digests and URLs are fixed in [the build tool](../tools/firmware.mbtx); SDK digests are fixed in [the setup action](../.github/actions/setup-moonbit/action.yml). Downloads and cache hits are verified before extraction. The Mbed TLS release archive has SHA-256 `8fb65fae8dcae5840f793c0a334860a411f884cc537ea290ce1c52bb64ca007a`, matching the [publisher checksum](https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-3.6.6/mbedtls-3.6.6-sha256sum.txt). The upstream [license](https://github.com/Mbed-TLS/mbedtls/blob/mbedtls-3.6.6/LICENSE) explicitly allows the Apache-2.0 choice. Retaining an upstream alternative-license text does not select its GPL option.

The HTTP parser's staged warning configuration is adjusted by the build tool; its existing upstream modification notice is retained. Mbed TLS is fetched independently of U-Boot and receives no U-Boot transform patch. The notice package retains the full Core notice and GNU EFI package copyright file, which also describe upstream files not linked by every profile. Compiler/runtime or dependency updates require this inventory and generated notices to be checked again.

## Remaining U-Boot boundary

The former native SHA benchmark linked GPL-only U-Boot objects into an Apache-licensed test and has been retired. The independent applications do not use those objects.

The custom U-Boot build, media command, embedded-application patch, A/B environment and firmware hash transform still belong to the existing firmware path. Their current licenses and notices remain in force while replacement normal boot, browser installation, signed updates, confirmation and rollback are verified. Passing read-only diagnostics or offline installation alone is not sufficient to remove this path. Track that retirement in [#236](https://github.com/openlepus/openlepus/issues/236), and coordinate installed Linux runtime changes through [#228](https://github.com/openlepus/openlepus/issues/228).

EDK II used for ARM64 virt is separately supplied external firmware. The QEMU firmware-configuration loading used by these tests is a virtual-board mechanism; it is not evidence that a physical board can recover after loss of its entire boot medium. Hardware boot firmware and recovery placement require separate qualification.
