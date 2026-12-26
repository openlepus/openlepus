# BPI-R3 TF system-operation contract

[REL-TF #329](https://github.com/openlepus/openlepus/issues/329) tracks the
[local TF profile](bpi-r3-hardware.md#first-boot-with-local-addresses).
The restart and reset paths use the direct Linux boot session. Physical
qualification of the normal and independent recovery paths remains open.

## Current boundary

The physical image uses the direct board boot path. Its
[builder](../tools/image.mbtx) retains the seven reference SD partition
descriptors and adds the OpenLepus state partition as p8. The
[Compact SD profile](bpi-r3-hardware.md#compact-sd) boots a kernel and
device tree from the FIT in p7 and mounts the read-only root from p9.
The 4 GiB lab profile keeps the initramfs in p7. Both use one system slot.

| Region | Current purpose | Operation boundary |
| --- | --- | --- |
| p1 BL2, p4 FIP | SD boot firmware | Application restart, reset and update must not rewrite them. |
| p2 U-Boot environment | Two checksummed environment copies | Their generation is not an application trial ID or an established A/B acceptance record. |
| p3 factory | Reference partition descriptor | No application write authority. Preserve the original board's calibration and onboard media separately. |
| p5 recovery, p6 install | Retained descriptors | A descriptor alone does not establish a populated, independently bootable recovery image. |
| p7 production | Fixed Linux payload locations | No second application slot or transactional activation is established. |
| p8 state | Confirmed settings and persistent DHCP data | Require the expected mounted volume before accessing records; never fall back to the uncovered directory. |
| p9 rootfs (Compact only) | SquashFS system files | Restart and reset leave this partition unchanged. |

On the local TF image PID 1 requires its packaged operations marker and
the BPI-R3 compatible string before granting a direct boot session.
The [Web channel](../apps/manager/internal/dashboard/channel.mbt) and
[executor](../services/firmware/update.mbt) admit only restart and reset
on that path. Neither operation opens a virtual update disk. The TF
dashboard omits upload and activation controls. Other direct images
retain their existing capabilities.

## Restart and reset decision

Separate direct-board restart/reset availability from installed-image
update availability. Retain the existing operation paths, typed receipts,
device change gate and [bounded publication](service-management.md#current-images).
The board adapter supplies the actual capabilities; a browser cannot select
a device path or assert that a target is writable.

| Operation | Required owner and admission | Result after reconnect |
| --- | --- | --- |
| Restart | Current same-origin Web request, matching device boot session, current controller, no conflicting trial/write/shutdown; PID 1 owns reboot. | A new boot session, current network observation and retained confirmed settings/eligible leases. A receipt alone is not reboot completion. |
| Reset | Same owner/change gate, explicit reset confirmation, verified writable state volume and documented deletion set. | Fresh setup with reset network records and lease initialization state; established identity and system/recovery contents remain. |
| Service restart | The selected role's real supervisor owns retirement and replacement under [#225](https://github.com/openlepus/openlepus/issues/225). | Fresh instance identity and independent service evidence; unrelated roles remain unchanged. |
| Install/update/confirm | An explicitly supported board layout, package contract, independent recovery and durable activation protocol. | Unsupported until the update checkpoint below is accepted. |

A direct board needs a real boot-session identity independent of A/B slot
selection. Publish it through the existing public state, keep it constant
across manager/controller restarts and change it on a device reboot.
Missing or stale identity leaves a restart request unavailable. Do not
invent a second writer for network configuration or a new browser-owned
operation timer.

The Linux reset path stages a synchronized `reset.tmp`, renames
it to `reset` without replacing an existing intent and syncs the directory.
A staged file alone never authorizes deletion. Before starting the network
owners, recovery requires a regular marker containing exactly `yes`. It
removes only these names on the mounted state volume.

- `settings` and `wireless`, including their `.prev`, `.tmp` and `.setup` files
- `dhcp-lan.v1` and `dhcp-radio.v1`, including their `.tmp` and
  `.initialized` files

Sync the directory before removing the marker, then sync it again. Recovery
can repeat after interruption. Preserve `identity`, boot and recovery data,
and every unrelated file. Do not scan for files to remove by prefix. On TF,
the manager pins the mounted state directory and checks its mount ID,
filesystem, source, device number, writable flags and SD partition
metadata before staging intent. A stale boot token or an unconfirmed
trial prevents both restart and reset. Verify the boot ID changed after
reconnect. After reset, verify the original LAN settings and certificate
fingerprint as well.

The receipt must distinguish acceptance, failure and uncertainty; no client
retries a write merely because contact was lost.

## Independent read-only recovery

The [same-card emulator test](testing.md#verify-rescue-on-the-same-virtual-tf-card)
adds an opt-in EFI image and separate device tree in p5. The two p2
environment copies allow manual selection and fallback when loading Linux
returns an error to U-Boot. A running kernel that hangs cannot trigger
this fallback. The regular local TF build leaves p5 empty.

Rescue reports the direct TF layout as unsupported for installation.
It serves diagnostics and refuses write requests. The test hashes the
whole virtual card immediately before and after each Rescue session.
Normal Linux boots may initialize p8 and run outside that comparison.
This experiment grants no physical write authority and does not qualify
a TF installer or power-loss recovery.

## Signed TF update checkpoint

Deferred beyond the [first wired release](first-release.md). The following
requirements apply to future updates and repair of existing installations.

The current single-payload card cannot meet inactive-slot update and
rollback merely by replacing `/dev/vda` with an MMC path. Reuse the existing
package verifier, bounded streaming rules and independent Rescue, but keep
the board storage and boot-selection adapter explicit.

Before enabling a TF upgrade write, the implementation must supply all of these:

1. A reviewed versioned card layout with bounded system destinations, an
   independent recovery location and protected boot/identity/state ranges.
   Identify the actual target using trusted board/media facts; reject
   ambiguous, unsupported, read-only or unexpectedly changed media.
2. A known-good system that survives an interrupted inactive write. Define
   what selects the next system, how a one-shot attempt is consumed, who
   confirms it, how expiry restores the confirmed system and what happens
   when each record write or flush fails. U-Boot environment redundancy
   alone does not establish these properties.
3. A board-compatible signed package and exact component/range checks.
   Verification, bounded write and readback precede activation. Request
   cancellation cannot activate partially written media. Keep the
   [existing format boundaries](firmware.md#boot-and-update-rules) explicit;
   neither format name converts the card layout.
4. Physical read-only recovery accepted under
   [H2](https://github.com/openlepus/openlepus/issues/14) with Linux unavailable,
   before any repair/update write is enabled. Then qualify interrupted TF
   update, confirmation, expiry/rollback and repair on designated expendable
   media. Original onboard firmware/calibration and the original boot path
   remain outside the write set.

This is a remaining board layout/boot integration decision, not a completed
storage adapter. The design does not select new sector assignments or
authorize in-place conversion of the working card. Review any new firmware port
or storage-layout project separately when scheduling upgrades. Virtual A/B
test results cannot waive that decision or establish physical durability.

## Evidence and implementation sequence

| Phase | Check | Gate to the next phase |
| --- | --- | --- |
| Admission model | Direct restart/reset, upgrade refusal and recovery capabilities, unknown/stale boot identity, conflicting trial and shutdown. | A target cannot acquire an operation by supplying a slot name or CLI input. |
| Host and isolated guest | Existing write gate, reset interruption, reply loss, manager replacement, Shell-free Web and exact process ownership. | Owner and state behavior agree with independent observations. |
| TF baseline | [SD1 #328](https://github.com/openlepus/openlepus/issues/328), H1, stable identity handoff and repeated unattended cold boot. | Hardware integration uses a recoverable supported card. |
| Read-only recovery | H2 with normal Linux unavailable, accurate capability/media results and unchanged protected contents. | Only then consider the reviewed write contract. |
| Physical system operations | Restart/reset, interrupted first installation and retry on designated media, both Web locales and independent client recovery. | Record revision, artifacts and limits in the release candidate. |

Review the board contract and demonstrate independent read-only recovery
before testing the initial write and retry on disposable media.
Restart/reset can proceed after the physical baseline without waiting for
an A/B layout decision.
No phase reopens physical Wi-Fi, eMMC installation or modification of
onboard boot firmware.
