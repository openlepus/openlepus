# Wired baseline for architecture reviews

Compare with [fc39480](https://github.com/openlepus/openlepus/tree/fc39480417d711baa14a603016ad4722704b77b8)
before moving an owner or replacing a test. Scope follows the
[first wired release review](first-release.md). This is one observation per
listed workload. Timing samples are neither percentiles nor release budgets.

See [storage and RAM on constrained targets](constrained-targets.md) for media limits and mapped writes.

## Build and installed files

Use the [pinned development environment](development.md#toolchain) on Linux
x86-64. The local build and hosted CI used Moon 0.1.20261215 and moonc
1.0.0-rc2+5c9cb3262-nightly. Native code targets LLVM and the dashboard
targets Wasm-GC. Use the matching core, locked APK inputs and kernel
gen_init_cpio tool from the [guest build](testing.md#build-the-guests).

For the local measurement use a clean checkout with the default build
directory and a private output directory. The hardware profile builds
a **private, provisioned** archive. Do not upload or distribute it.

```sh
umask 077
moon run tools/build.mbtx -- arm64 device
moon run tools/image.mbtx -- device --hardware
stat -c '%n %s' _build/aarch64/{board-init,lepus} _build/device-hardware/boot.cpio
```

| Local ARM64 production profile | Bytes |
| --- | ---: |
| Board PID 1 | 241,608 |
| Multi-call service executable | 4,777,824 |
| Regular file payload, counting linked data once | 8,837,019 |
| Uncompressed boot.cpio including metadata and padding | 8,844,800 |

### Reproduce a comparison

After the production build above, run [the size report](../tools/size.mbtx)
from the same checkout. Keep each output private. Build the candidate in
its own checkout with the same SDK and options and compare with a copy of
the first report. The second command also works as a repeatability check
before changing code.

```sh
mkdir -p .local
moon run tools/size.mbtx -- > .local/reference
moon run tools/size.mbtx -- --compare .local/reference
```

The report records the current checkout and SDK. It cannot establish which
revision produced a pre-existing build directory. Rebuild first. Use GNU
nm and readelf, LLVM size and objcopy, Node, dumpimage and gzip. The archive audit
checks the production identity, linked commands and pinned system files.
Each metric is in bytes except file, inode and symbol alias counts. Deltas
subtract the reference. Added and removed keys are listed separately.
Sections include memory-only entries such as .bss. Only sum the package
rows to reproduce .text. The async driver measurement overlaps those rows.

Kernel bytes and logical card capacity are optional observations outside the
archive totals. A hardware card requires matching FIT kernel and SquashFS
root bytes at the BPI-R3 boot offsets. An absent image is reported as
unavailable. A mismatched image or incomplete reference fails the command.
Neither command writes media.

Use [readNewc](../tests/e2e/host/shared/archive.mbt) on the complete archive.
Filter by regular file mode and sum data lengths. The writer places each hard
link group's bytes on one member. The sample had 37 regular names and 30
distinct inodes. The [production program check](../tests/e2e/host/lab/device.mbt)
and [private identity check](../tests/e2e/host/lab/image.mbt) passed. Repeat both
on a fresh build. Certificate lengths may vary. Measure the kernel, partition
capacity and actual media usage separately. This archive excludes the kernel
and does not measure memory consumption.

### Measure a fresh wired TF build

Use the local-address profile for the [fresh TF image](bpi-r3-hardware.md#first-boot-with-local-addresses).
Run the first command on the baseline. Keep its report for the second
build and pass that file to the second command.

```sh
moon run tools/size.mbtx -- --tf-local > .local/tf-reference
moon run tools/size.mbtx -- --tf-local --compare .local/tf-reference
```

The TF report checks the local identity markers, certificate links,
production programs and linked data. A report from the provisioned
profile cannot serve as its comparison input. The optional card check
compares the FIT kernel and SquashFS root at their boot offsets. Run the
[template test](../tests/e2e/host/bpi_r3/identity_test.mbt) separately to
inspect fresh state and verify independent initialization.

One local pair compared the application sources of
[9312b71](https://github.com/openlepus/openlepus/tree/9312b71) and
[974c136](https://github.com/openlepus/openlepus/tree/974c136) across the
kernel diagnostics change. The earlier build used a local integration
of the image recipe. Both cards used the same 8,425,480-byte kernel.

| Bytes | Earlier TF | Diagnostics TF |
| --- | ---: | ---: |
| Stripped lepus | 4,890,616 | 4,897,736 |
| Web assets | 545,558 | 553,617 |
| Regular file payload, counting linked data once | 8,887,347 | 8,902,526 |
| CPIO | 8,894,976 | 8,910,336 |
| gzip -3 ramdisk before header | 4,026,608 | 4,032,123 |
| Raw card | 4,294,967,296 | 4,294,967,296 |
| Whole card compressed with zstd -9 | 8,293,549 | 8,299,054 |

The extra 15,179 payload bytes split between lepus and Web assets. The
firewall stack stayed at 3,207,464 bytes. The raw images also differed
in the boot environment and state partition, so the compressed card
difference cannot be attributed solely to diagnostics. The provisioned
baseline above has a different identity and page set. Keep it as a
historical reference and repeat these measurements on the selected build.

### What takes space in the private image?

The [BPI-R3 image recipe](../tools/image.mbtx) compresses the archive before
adding the 64-byte U-Boot header. The following produced 3,988,576 bytes
(3.80 MiB) for this sample, before the header. The 8.44 MiB archive, the
compressed ramdisk and the full card image are different measurements.

```sh
gzip -n -3 -c -- _build/device-hardware/boot.cpio | wc -c
```

| Contents | Uncompressed bytes | Share of archive |
| --- | ---: | ---: |
| lepus, one inode for seven service names | 4,777,824 | 54.02% |
| nft and its complete dynamic dependency chain | 3,207,464 | 36.26% |
| Web assets including 405,748 bytes of Wasm | 608,051 | 6.87% |
| PID 1, shared by /init and /sbin/init | 241,608 | 2.73% |
| Configuration, private provisioning and license | 2,072 | 0.02% |
| Other entries, symlink data, headers and padding | 7,781 | 0.09% |

The [build](../tools/build.mbtx) compiles providers_production with
`--release`, then runs llvm-strip. The intermediate ELF has symbols and
debug information (6,085,872 bytes). The archived ARM64 executable matches
the stripped output byte for byte. Both executables are statically linked.
Their .text sections match at 3,733,040 bytes. The stripped file has no
.debug_info or .symtab. The production [archive check](../tests/e2e/host/lab/device.mbt)
verifies the hard links for network, manager, httpd, dhcpd, dnsd and ntpd.

The [firewall adapter](../apps/network/forwarding.mbt) lists tables and
applies rules using /sbin/nft. Inspect ELF dependencies with readelf on the
[packaged programs and libraries](../tests/e2e/host/lab/catalog.mbt).

| Firewall dependency | Bytes |
| --- | ---: |
| nft | 67,544 |
| libnftables | 804,096 |
| musl loader and libc, one payload | 723,480 |
| GMP | 460,616 |
| readline and ncursesw | 747,104 |
| libnftnl, Jansson and libmnl | 404,624 |

The current nft executable directly needs readline, which needs ncursesw.
Test a noninteractive build before considering removal. Check rule application,
table queries, NAT, failure reporting and license obligations. Deleting either
library from this image would break the dependency chain.

The [Manager](../apps/manager/internal/dashboard/server.mbt) selects Router
on direct TF. Guest and System HTML in both locales account for 67,644 bytes
in the same archive. Verify all consumers before narrowing page packaging.
Keep the installed-image regression profile separate. No files were removed
from this measurement.

### Noninteractive nft experiment

Retain Alpine's complete package and its dependencies for the first release.
The [firewall owner](../apps/network/forwarding.mbt) uses the CLI for both
table inspection and rule loading. Only the executable links readline
directly. A private build of upstream `src/main.c` with the interactive
backend disabled linked just libnftables.so.1 and musl. All other shared
objects matched the [package list](../platform/linux/lab.packages).

| ARM64 device at `0ce6752` | Packaged | Probe | Saving |
| --- | ---: | ---: | ---: |
| nft executable | 67,544 | 13,264 | 54,280 |
| nft and runtime dependencies | 3,207,464 | 2,406,080 | 801,384 |
| Raw CPIO | 8,844,800 | 8,043,520 | 801,280 |
| gzip -3 | 3,988,565 | 3,686,674 | 301,891 |

The probe used the [1.1.5 source](https://netfilter.org/projects/nftables/files/nftables-1.1.5.tar.xz)
with SHA-512 `01fbbea43fd01250b0176a200dfdb6b84d3d51156cc2350acb25a5e66960e1908c3d17a0363baddb32897ea8bea0569b67500a94f708c8587b0e29402f51cbb6`,
matching Alpine 3.23 r2. It used Clang 23.1.6 targeting aarch64-linux-musl,
LLD 23.1.1, the [pinned Linux headers](../tools/build.mbtx), musl PIE
startup objects, `-Oz`, strong stack protection, RELRO and immediate binding.
The private config selected GMP and JSON, the upstream version and release
name, and /usr/share for includes. It defined no line editor. Two stripped
links yielded SHA-256 `51fad49ff7c7e3d8431c117b87d3871c5889cb9443dda6e97a5fdee53b4e92d1`.

The following SHA-256 values identify the additional Alpine 3.23 aarch64 inputs.

```text
8e3a2e5b78069ebd1307cb092972de2f95deb0b21b866a788d1ac7d6972db43e  musl-dev-1.2.5-r24.apk
f0c8c87730d1e0ce3cda77185939db0285d627e200f2b3f1a759c7baa3919c61  gmp-dev-6.3.0-r4.apk
f864d8305a839cf1a7aa2a753725ba9a8c3e62e1e6b81900d4257b0490bbd78c  jansson-dev-2.14.1-r0.apk
c3b1fe7c6a9eb37b7e1b655e0e4d947918d79283cd77d9ecb4b1be23c08f63da  libmnl-dev-1.0.5-r2.apk
26cb73422482db4d5b1bc9d183c73bf9a653e7f06f3730d2591cc06b868ac4b8  libnftnl-dev-1.3.0-r0.apk
```

In isolated ARM64 guests both variants listed tables, loaded a rules file,
replaced it, rejected syntax and missing-chain errors without changing
the active ruleset, then restored the original. Separate BPI-R3 emulator
runs exercised DNS forwarding and NAT with independent peers, a silent
WAN DNS probe, DHCP renewal, local DNS and HTTPS through a rejected
transaction after policy loads. The fault wrapper was excluded from sizes.

The Alpine recipe labels the package GPL-2.0-or-later. The CLI source header
specifies version 2. Keep the probe private. Adoption would require maintaining
the configuration against upstream changes, reviewing the source notices
and preparing corresponding source and build instructions alongside the
existing dependency inventory. The measured reduction alone does not justify
a separate release build or a change to the firewall writer.

### Inside lepus

The [production catalog](../apps/network/command_catalog/production/moon.pkg)
links six roles into one executable. The [ARM64 driver](../tools/driver.mbtx)
uses static linking and LLVM optimization level 2. Runtime decisions such as
the installed-slot check can reject an operation while leaving its code in
the executable.

| ELF section group | File bytes | Share of stripped file |
| --- | ---: | ---: |
| .text | 3,733,040 | 78.1% |
| .rodata, including 132,780 bytes of MoonBit layout data | 622,684 | 13.0% |
| .eh_frame and .eh_frame_hdr | 249,636 | 5.2% |
| Other data, tables, headers and alignment | 172,464 | 3.6% |

Use `readelf -SW` on the stripped file and its intermediate. For the breakdown
below, read `nm -S --radix=d` from the unstripped providers_production.exe.
Keep t/T symbols, omit mapping symbols beginning with a dollar sign, count
aliases once by start address and check for overlapping ranges. Group by the
leading package in the mangled name. The remaining 5,804 bytes of .text
without a counted symbol are included in the last row.

| Text symbol group | Bytes | Share of .text |
| --- | ---: | ---: |
| OpenLepus services | 613,340 | 16.4% |
| moontls, mooncrypt and mooncred | 605,172 | 16.2% |
| OpenLepus daemons | 463,128 | 12.4% |
| OpenLepus network | 459,980 | 12.3% |
| Core async | 447,972 | 12.0% |
| OpenLepus manager, model and web | 287,604 | 7.7% |
| Other core and builtin prefixes | 271,676 | 7.3% |
| moonzip and moonhttp | 158,484 | 4.2% |
| `__moonbit_main` | 111,080 | 3.0% |
| Other dependencies, native code and unattributed bytes | 314,604 | 8.4% |

The services group includes router (264,072 bytes), firmware (90,224)
and netlink (62,000). Daemons include httpd (198,624), dhcpd (137,700),
dnsd (84,160) and ntpd (35,824). TLS also imports compression codecs for
certificate messages. The browser Wasm is a separate file.

A second view cuts across those rows. Symbols containing `async__driver`
cover 1,591,968 bytes, or 42.6% of .text. Examples include the router loop
(57,968 bytes), DHCP run (29,164) and router snapshot (28,384). These
functions include application logic, continuations and error paths. Their
sizes overlap the package totals and do not measure pure scheduling overhead.
Inlining and shared specializations also prevent reading a package total
as the saving from removing a feature.

### Size-only experiment

In an isolated copy of the same revision, replace only the Install arm in
[the executor](../services/firmware/update.mbt) with
`Install(_, ..) => Unavailable` and repeat the ARM64 device build.
Leave restart, reset and confirmation compiled in. The stripped lepus went
from 4,777,824 to 4,663,632 bytes, a reduction of 114,192 bytes (2.39%).
Compressing each executable alone with gzip -n -3 saved 52,576 bytes.
Board PID 1 was byte-identical. The firmware symbol group fell from 90,224
to 20,668 bytes. Other reachable code and data also changed.

This probe measured link reachability only. It was never deployed or used
for functional acceptance. Keep existing installation and upgrade tests.
A future profile split needs separate compatibility checks for the installed
guests that use this same binary.

### Direct device packaging decision

On `0ce6752`, the [page generator](../apps/manager/build_pages/main.mbt)
produces the same HTML for both languages. The direct device archive now
selects Router and the common stylesheet through `device.list`. The installed
image still consumes `board.list` and can select System. Guest and installed
manifests compared byte for byte with the originals. Restore the device
pipeline's `board.list` input if another profile becomes reachable there.

| Independent change against the full image | Stripped lepus | CPIO | gzip -3 |
| --- | ---: | ---: | ---: |
| Select only Router HTML on direct devices | 0 | −68,096 | −10,181 |
| Omit the Install executor in a disposable build | −114,192 | −114,176 | −53,318 |

Adopt the page selection. Keep the single executable. The
[request handler](../apps/manager/internal/dashboard/channel.mbt) refuses
system actions without a slot before creating an operation. The same binary
also serves installed guests. A second link profile would require another
executable mapping and compatibility tests for a modest saving. The probe
kept confirmation, restart and reset in source and was never booted.
Independent preboot Rescue assets are outside these lists.

## Hosted runs

Keep host coverage separate from guest and browser observations. Only combine
matching revisions with known overlap, and flag missing traces explicitly.
Both workflows ran on the same main push. Use elapsed time from workflow
start to final update. Durations overlap. For [CI](https://github.com/openlepus/openlepus/actions/runs/50969246552)
the elapsed time was 10 min 49 s. The [ARM64 system run](https://github.com/openlepus/openlepus/actions/runs/50969246432)
took 21 min 55 s including planning. The native guest job took 17 min 09 s.
A documentation-only PR skips system tests and cannot supply a comparison.

Use the pinned [workflow](../.github/workflows/guest.yml), including its
machine, RAM, vCPU, build profile and fixture selection. Use isolated links,
loopback forwarding and disposable media. Read the following named diagnostics
from the matching jobs. Keep repeated boots, firmware fallbacks and deliberate
fault injections separate.

| Job and workload | Observed result | Measurement boundary |
| --- | --- | --- |
| bpi-r3, [WAN unplugged](../tests/e2e/host/bpi_r3/dashboard_test.mbt), hardware profile in QEMU | PID 1 at 9,232 ms, wired network 9,779 ms, HTTPS 10,344 ms, fresh dashboard 11,153 ms | From [console driver start](../tests/e2e/host/bpi_r3/board_test.mbt) in the hardware-profile invocation. [First GET and Chrome](../tests/e2e/host/bpi_r3/dashboard_test.mbt) check HTTP 200 and fresh state separately. |
| network, [forwarding](../tests/e2e/host/lan/forwarding_test.mbt), direct Linux, 1 vCPU | First translated round trip at 926 ms cold and 1,117 ms warm | Use the forwarded row, sampled every 50 ms from QEMU launch or software restart request. The later routing marker includes other services. |
| services, [lease recovery](../tests/e2e/host/lan/lease_recovery_test.mbt) | INIT-REBOOT to ARP 19.0 ms. Full 4,096-slot archive to ACK 699.7 ms | Distinct recovery scenarios and end events. DNS remained available during the full-archive case. |
| native, [LAN suites](../.github/ci/lan.sh) | Passed DHCP name reconciliation, TCP DNS on both leased interfaces, WAN lease expiry and upstream recovery | Independent guest clients. No sustained DNS throughput or saturation limit inferred. |
| native, [provider accounting](../tests/e2e/host/lab/workers.mbt) | DNS 672 KiB, DHCP 446 KiB, combined 1,118 KiB | Proportional set size at first verified lease and DNS readiness, guest uptime 11 s |
| services, [two readers](../tests/e2e/host/lan/activity_test.mbt) | Guest idle 49,108 KiB and sampled peak 51,328 KiB. No history frames during 5.5 s idle. Largest history frame 5,707 bytes. Trial visible after 1,283 ms. | Guest total minus available memory from the observed feed. Peak over delivered samples only. Idle history silence says nothing about CPU usage. |

No matching physical TF boot, idle CPU, memory peak or packet timings were
collected for fc39480. A spare TF card booted unattended once with the earlier
0630f07 serial rescue image. A separate d27d665 RAM boot passed pinned HTTPS,
SSE, DHCP and local DNS checks. The earlier card had intermittent MMC read
failures. [SD1](https://github.com/openlepus/openlepus/issues/328) still needs
repeated cold starts. Keep both cards intact. At H1,
record board revision, media geometry, image identity, port, clock source,
client and repetitions. Use power-on to first wired success on hardware and
report it separately from QEMU. For CPU comparisons sample process CPU deltas
over equal idle intervals with identical subscriptions and network load.

### Physical RAM boot checks

Two consecutive warm starts on a dedicated BPI-R3 used the serial rescue
profile with the WAN link down. The first moved from d27d665 to fc39480
through the earlier maintenance login. The second started 7ab030c from
fc39480 through the direct maintenance shell. The production UART remains
log-only.

For each run, take exclusive control and match the running certificate to
a known setup card before using UART. Abort on an unknown pin or console
profile. Bound the console and transfer waits. Check the byte count and RAM
CRC32 for the kernel, ramdisk and device tree against the local candidate
before booting. Keep the saved boot policy and TF image intact.

Both runs reached routing readiness. Each candidate served the system API
over wired HTTPS on port 443 with its own pinned certificate. The client
rejected the previous pin on the second run. The SSE snapshot
reported a current controller and ready wired storage. The client's dynamic
IPv4 address matched one lease and its local DNS answer over both UDP and
TCP. These checks reused the TF state partition. They do not establish a
fresh DHCP exchange, a cold power-on result or a first boot on blank media.

## Ownership and rollback

Imports should lead from entry points through services to portable rules.
The adapter supplies real time, I/O and completion identity. Each row gives a
boundary at which an individual change can be reverted without migrating state.

| Change under review | Shared decision and owner | Keep outside the rule | Evidence before retiring the old path |
| --- | --- | --- | --- |
| E2E entry points in [run.mbtx](../tools/run.mbtx) and Actions | One runner selects cases and owns guest cleanup. Independent peers judge replies. | Chrome, serial, packet fixtures and disposable storage | Compare case IDs, skips, failures, cancellations and traces. Keep direct Node entry points until parity. |
| [FreeBSD staging](../platform/freebsd/stage.sh) and Linux daemons | DHCP worker owns lease publication per scope. DNS worker owns query and upstream lifetime. | Link access, peer credentials, checkpoints, platform clocks and durability | Compare installed roles, restart, stale replies and DNS under lease churn. Restore staging per worker if imports change behavior. |
| HTTP and dashboard on Linux and FreeBSD | HTTP owns admission and request bounds. Manager owns projection. Controller alone mutates network intent. | IPC credentials, socket readiness, process isolation and preboot transport | Keep existing bindings until LAN refusal, cancellation, both HTTP versions and reconnect pass. |
| [DHCP datagrams](../libs/model/service/dhcp/datagram.mbt), [ICMP](../libs/model/icmp/echo.mbt) and [Zephyr DNS](../platform/rtos/zephyr/dns.mbt) | Share byte arithmetic only. Each protocol owns acceptance and checksum policy. | VLAN membership, link delivery and optional UDP checksum policy | Retain independent odd-length and malformed vectors. Revert the caller separately if bytes or resource bounds change. |
| [Trial](../libs/model/service/trial.mbt) and [DNS attempts](../libs/model/service/dns/forward.mbt) | The controller owns trial ID and deadline. The forwarder owns attempt membership and generation. | Actual save result, elapsed time units, PF or netlink, active socket identity | Replay equal deadlines, failed saves, manager loss, cancellation and late replies. Restore the previous transition before changing persistence. |
| [RestartGate](../libs/model/service/restart.mbt) shared by init and the network owner | Each supervisor serializes admission and completion for its own targets. | Peer authentication, PID and start time, signal delivery and reaping | Reject stale owners and conflicting retries. Retain existing handlers until production proofs and guest replacements agree. |

## Review criteria

- Stop and revert the affected change on an unsafe write, unauthorized action,
  lost lease, broken forwarding or rollback, stale completion, false success or
  missing independent coverage. Reproduce the failure before proceeding.
- Preserve the [verification inventory](development.md#verification-inventory).
  The baseline has 111 tracked generated interfaces, 58 E2E test files and
  12 modules directly importing playwright-core 1.66.0 in that directory.
  Inspect the [service interfaces](../libs/model/service/pkg.generated.mbti),
  including Trial and RestartGate, and the [DNS](../libs/model/service/dns/pkg.generated.mbti)
  and [DHCP](../libs/model/service/dhcp/pkg.generated.mbti) contracts.
  CI reported 788 LLVM and 391 Wasm-GC tests passing. Both Z3 and cvc5 proved
  all nine packages (143 and 325 solver goals respectively). Goal splitting
  varies. Diff exported signatures, assertions and assumptions, not just counts.
  FreeBSD staging checks LLVM compilation. Require separate guest evidence
  for runtime changes and separate Zephyr runs for affected packet paths.
- For a proposed timing or size change, repeat both revisions with identical
  workloads and cache conditions. Use at least three paired runs and report
  medians, range, failures and runner cost. A reproducible tenfold slowdown
  triggers escalation even without functional loss. For CI sharding use the
  [existing comparison](https://github.com/openlepus/openlepus/issues/178)
  of three repetitions per profile and at most 10% extra runner minutes.
- Aim for at most 4 MiB stripped lepus, 7.5 MiB boot.cpio and 3.5 MiB
  gzip -3 ramdisk before the header. These are soft targets. Retain a larger
  image when needed for correctness, recovery or maintainability.
- Investigate any median regression
  above 10% in boot, first forwarding, sampled memory or CI elapsed time and
  any unexplained production payload growth. Repeat noisy comparisons before
  attributing a change. Document the cause and accept the tradeoff explicitly
  or restore the previous implementation. These are review triggers. Set device
  performance guarantees from separate hardware measurements.
