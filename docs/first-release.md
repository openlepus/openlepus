# First wired release review

Use this checklist for a new BPI-R3 and fresh TF media. It fixes the scope for
0.0.1 and records the starting point at [fc39480](https://github.com/openlepus/openlepus/tree/fc39480417d711baa14a603016ad4722704b77b8).
No board or public image is certified here. The [earlier baseline](baseline.md)
preserves historical behavior. The current access contract supersedes its login
assumptions.

## Which image can do what?

| Profile | Owner and intended use | Limits and refusal to check | Evidence required |
| --- | --- | --- | --- |
| BPI-R3 TF Linux, production | PID 1 supervises roles. Network Controller owns the wired LAN, WAN and rollback. Manager serves local operations through httpd. | Shell omitted, UART log only. Keep management off WAN. Refuse firmware upload and confirmation. The local-address profile enables [restart and reset](tf-system-operations.md). | Independent wired peer, Chrome and serial evidence on the same physical candidate after emulation |
| Optional native maintenance | The same network owners plus the [local toolbox](../services/shell/README.md) | Direct UART access requires physical control. Verify timeout, exit and re-entry. Keep privileged legacy serial rescue out of production. | Separate archive and session checks with Manager unavailable |
| Installed Linux on virtual media | Direct and legacy EFI guests exercise native roles, storage and recovery | Installed slot operations include update paths. Keep these test images out of the first public TF package. A virtual disk or slot cannot authorize TF writes. | Isolated ARM64 guests and disposable disks |
| UEFI Web Rescue | [Rescue server](../apps/rescue/server/) and EFI adapters provide diagnostics before Linux. Optional volatile DHCP and local DNS. | Installation requires a provisioned writer and verified media. Reject unknown layouts, mismatched receipts and unauthorized writes. Treat the BPI-R3 fallback as read-only until independently qualified. | Separate EFI guest checks, then physical recovery with Linux unavailable |
| Standalone U-Boot Rescue | The shared server uses raw Ethernet, clock and console callbacks. | Fixed IP, read-only HTTP. No block port, installation, DHCP server or DNS. Refuse write requests and compare media before and after. | [Emulated fallback](../tests/e2e/bpi-r3-rescue.test.mjs) only |
| [FreeBSD ARM64](../platform/freebsd/README.md) | Experimental Controller, Manager and httpd use Unix IPC, PF, DHCP and local DNS. | Restrict changes to supported lab plans. Temporary state, no automatic supervision or durable reboot claim. | Stage and compile separately from dual-NIC QEMU client checks |
| [Zephyr](../platform/rtos/README.md) | Experimental MoonBit switching, VLAN and per-LAN services on emulated flash | Isolated HTTP lab only. Deny traffic across unauthorized VLANs. No physical switch or flash endurance claim. | [Independent QEMU peers](../tests/zephyr/README.md) |
| Browser, Wasm-GC | Dashboard and Rescue render device state and submit explicit operations. | Stale state cannot authorize a write. A reconnect must not replay commands or extend a trial. | Real Chrome in English and Simplified Chinese after independent device checks |

## First-use checklist

The identifiers below keep the original inventory stable. Each included journey
needs a named profile, source and artifact revision, independent result and
remaining limits on the final candidate. Missing evidence stays open.

| ID | Acceptance for this release | Owner or remaining check |
| --- | --- | --- |
| F01 | Cold boot unattended from a supported TF card. Verify geometry, stable port identities and untouched onboard media. | [SD1](https://github.com/openlepus/openlepus/issues/328) and [H1](https://github.com/openlepus/openlepus/issues/13) need repeated physical cold starts. |
| F02 | Open HTTPS on LAN port 443 without WAN, synchronized time or prior setup. Verify the device fingerprint and deny WAN access. | [WEB1](https://github.com/openlepus/openlepus/issues/393), then repeat on the generic candidate |
| F03 | Two fresh initializations produce distinct persistent identities. Interrupt initialization and reject corrupt established state. Preserve identity on restart and reset. | [REL1](https://github.com/openlepus/openlepus/issues/442) needs physical checks on fresh media. Keep the provisioned variant private. |
| F04 | No login, Basic challenge or account setup. Restrict use to an isolated trusted LAN. Anyone reaching the port can administer the device. | WEB1 retains TLS and origin checks. Login and sessions are deferred. |
| F05 | Complete setup through the normal LAN edit. Reconnect at the new address. | Controller and Web client |
| F06 | Validate subnet, pool and reservation conflicts before changing service. | LAN owner and independent lease client |
| F07 | Acquire and renew WAN DHCP, switch to static IPv4 and recover from loss. | WAN owner and upstream peer |
| F08 | Verify translated traffic and WAN isolation from independent peers. Keep forwarding with the page closed. | Controller and packet policy |
| F09 | Check conflicts, renewal and eligible same-service leases across restart. | [DHCP qualification](https://github.com/openlepus/openlepus/issues/151) |
| F10 | Resolve lease names offline and forward UDP/TCP queries after upstream replacement. | DNS worker and independent clients |
| F11 | Bound demand, preserve local answers and report overload accurately. | [DNS overload](https://github.com/openlepus/openlepus/issues/134) |
| F12 | Confirm before expiry. Reject stale IDs, restore at equality and exercise failed saves and Manager loss. | Network owner, no subscriber required |
| F13 | Reconnect from a fresh snapshot after worker replacement over HTTP/2 and HTTP/1.1. | Feed and client |
| F14 | Compare live diagnoses and bounded history with observed outages and recovery. | Producers own units, freshness and missing values. |
| F15 | Map shipped diagnostic commands to bounded Web operations and explicit unsupported results. | [Toolbox](https://github.com/openlepus/openlepus/issues/17) and Web parity |
| F16 | Check opt-in direct UART sessions separately. Default images stay log-only. | Native maintenance profile |
| F17 | Reject stale, duplicate and conflicting scoped restarts. Preserve unrelated roles and leases. | [Actual supervisors](https://github.com/openlepus/openlepus/issues/225), including lost replies |
| F18 | Restart retains confirmed settings and eligible leases. Factory reset clears documented state and returns to offline setup. | [REL-TF](https://github.com/openlepus/openlepus/issues/329) needs physical persistence and recovery checks on the local-address profile. |
| F19 | Defer online updates, A/B redesign, firmware rollback, migration, compatibility and upgrade proofs. | Preserve existing regression tests. Verify refusal on every shipping profile. |
| F20 | Diagnose independently before writes. Interrupt first installation on designated disposable media and retry with the matching input. | [H2](https://github.com/openlepus/openlepus/issues/14) needs a proven safe physical procedure. Existing-slot repair is deferred. |
| F21 | Verify manual Rescue entry, failed Linux fallback and return to known-good boot. | H2. Emulated standalone U-Boot supplies read-only evidence only. |
| F22 | Distinguish absent media, failed reads and unsupported layouts. | [Media probe](https://github.com/openlepus/openlepus/issues/238) grants no write authority. |
| F23 | Report NTP observations accurately when available. | No clock adjustment or LAN time service required. |
| F24 | Retain simulated radio regression coverage. | No advertised physical Wi-Fi support. |
| F25 | Check English and Simplified Chinese, theme and formatting offline. | Dashboard and Rescue on offered profiles |
| F26 | Check narrow and desktop layouts, touch and keyboard. Preserve drafts, focus and visible trials during updates. | [Interface review](https://github.com/openlepus/openlepus/issues/332) |
| F27 | Inspect actual hard links, role ownership and dependencies. Exclude lab hooks, BusyBox and dnsmasq from production. | [Dispatch](https://github.com/openlepus/openlepus/issues/209) and [fresh installed profiles](https://github.com/openlepus/openlepus/issues/228) |
| F28 | Verify generic image identity, checksums, [component notices](firmware-licenses.md#wired-tf-system-files) and bilingual first-use and recovery instructions. | [REL2](https://github.com/openlepus/openlepus/issues/379) follows candidate acceptance. Publication is separate. |

## Release blockers

Stop for lost access or state, unsafe writes, leaked credentials, false success,
failed network rollback or unrecoverable boot (P0). Keep required journeys open
until demonstrated (P1). In particular:

- The [provisioned build](bpi-r3-hardware.md#provision-the-hardware-identity)
  includes a private key. Keep the card and setup information private.
  The experimental [local-address profile](bpi-r3-hardware.md#first-boot-with-local-addresses)
  requires a board without verified factory addresses. Its
  [template test](../tests/e2e/bpi-r3-identity.test.mjs) checks the production
  programs, pages, runtime key links, raw ramdisk and fresh state volume.
  Inspect the entire delivery package separately. Confirm identity on two
  physical media and verify how an operator obtains the certificate fingerprint.
- The [direct TF test](../tests/e2e/bpi-r3-operations.test.mjs) exercises
  restart and reset in both dashboard languages. Verify both on hardware.
  Check upload and confirmation refusal even with a valid origin and verify
  protected media stay unchanged. The separate provisioned image still lacks
  the direct TF operations marker.
- Read-only recovery alone cannot prove installation retry. Review the
  allowed TF ranges and independent fallback before any write. Preserve the
  working card. Missing spare media or an unverified recovery route blocks
  physical acceptance.

Use the [measurement record](freeze-measurements.md) for comparisons. Record
any changed capability and rerun affected journeys on the final revision.
