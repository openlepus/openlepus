# Zephyr five-port learning switch

Run this isolated experiment on x86-64 Linux. The guest uses the Zephyr
v4.3.0 Cortex-A53 board with its default 128 MiB RAM. No Linux guest, TAP,
host bridge, public upstream or physical media are involved.

## Reproduce

Prepare the [LLVM nightly and core](../../docs/development.md#moonbit-nightly).
Keep MOON_HOME and PATH pointed at that SDK. Use the Zephyr v4.3.0 release
source tree as ZEPHYR_BASE with its Python build dependencies on the active
Python path (including pykwalify, jsonschema, packaging, PyYAML and
pyelftools). No west workspace or external Zephyr modules are needed.

The lab used QEMU 10.0.13, LLVM 23 (llc and llvm-objcopy), CMake 4.3,
Ninja, dtc, a host C compiler and AArch64 GNU GCC 12.2. Set CROSS_COMPILE
to the absolute tool prefix ending in aarch64-linux-gnu-. Zephyr expects
GCC 12 to resolve include-fixed/limits.h. In the lab's private toolchain
copy this was a symlink to ../include/limits.h under the GCC version
directory. The empty module list below is for a standalone Zephyr archive.

Run from this directory with a fresh build directory.

```sh
export ZEPHYR_TOOLCHAIN_VARIANT=cross-compile
out=$(mktemp -d)
mkdir -p "$out/Kconfig"
touch "$out/Kconfig/kconfig_module_dirs.cmake"
cmake -S ../../platform/rtos/zephyr -B "$out" -GNinja -DBUILD_VERSION=v4.3.0 -DBOARD=qemu_cortex_a53
ninja -C "$out" -j8
cc -Wall -Wextra -Werror clients.c -o "$out/clients"
timeout -k 2 16 "$out/clients" "$out/zephyr/zephyr.elf"
```

## Reading the result

The harness exits zero only after the following checks. It then terminates
QEMU with SIGTERM. A timeout or missing marker fails the run.

- P0 reaches the application on the serial console.
- P1 checks 10,000 array results and balanced allocations using the
  SDK runtime on the 384 KiB Zephyr system heap. The switch, network services and buffers
  retain 17,245 requested bytes across this probe. Peak requested bytes
  were 18,277. These figures exclude allocator overhead, network buffers
  and stacks. The linker reported 1228 KiB of RAM for the image.
- P3 exercises the [MoonBit core](../../libs/model/switching/switch.mbt)
  with five independent virtio-net devices. Each has its own Unix
  socket pair. The host sends 34 baseline frames, compares every expected
  copy byte for byte and checks all five sockets for unexpected traffic
  for 60 ms after each exchange. Frame sizes exclude FCS and QEMU framing.
  The learned reply is 1,514 bytes. The initial unknown unicast is 60 bytes.

- P4 adds 22 exchanges after the baseline. The client changes the guest
  configuration over a private serial channel between frames. Every exchange
  verifies the selected ports, all copies and all five ports' counters.

## VLAN and port checks

The baseline uses access VLAN 1 and checks all 20 directed pairs, movement,
same-port filtering and flooding. The guest expires learned entries after
three seconds of source inactivity. The host waits four seconds to verify
renewed flooding. Use an idle host to avoid unintended expiry during a run.

The V command selects this topology.

| Port | Mode | PVID and untagged egress | Tagged egress |
| --- | --- | --- | --- |
| 1, 2 | Access | 10 | None |
| 3 | Access | 20 | None |
| 4 | Trunk | 10 | 20 |
| 5 | Trunk | None | 10, 20 |

Access ports reject tags. Trunks admit a single 802.1Q tag for any member
VLAN, including the native VLAN. Untagged ingress needs a PVID. The lab
rejects VID 0 and 4095, stacked tags and provider tags. It checks the same
MAC on two VLANs, preservation of priority and DEI on trunk copies, and
insertion and removal of tags on full-size frames. The 64-entry table
shares capacity across VLANs and replaces the least recently seen source.

The I command isolates ports 1 and 2 from each other while retaining
uplink access. D disables port 2 and flushes its learned addresses.
E enables it with the previous isolation and VLAN membership. These
commands are lab fixtures. Settings last for one boot.

Each UART record lists the ingress port and egress mask (bit zero means
port one), then five values per port in order. They are admitted frames,
requested copies, admitted bytes, requested bytes and drops. Drops include
ingress rejection and frames with no eligible output. Byte counts reflect
tag and padding changes. The harness checks the low 32 bits of the 64-bit
counters. Queue overflow and driver errors are outside these counters.

Run the core tests from the repository root.

```sh
moon test libs/model/switching --target llvm --deny-warn
moon test libs/model/switching --target wasm-gc --deny-warn
```

## Lab boundaries

The C adapter wraps net_recv_data before local MAC filtering and queues
up to four packets. It passes frames and uptime to MoonBit, which parses
the headers, decides where to forward and writes each output frame.
Zephyr 4.3 uses a 14-byte header allowance in the virtio driver. CMake
builds a private copy using NET_ETH_MAX_HDR_SIZE with VLAN support enabled
for 1,518 bytes without FCS. The SDK source tree stays unchanged.

Only serialized software forwarding is exercised. Switched frames bypass normal
IP reception. Loops, throughput and hardware offload remain
untested. Keep the image isolated. The build uses test randomness and
reports an RWX load segment and ignored LLVM debug metadata.

## P5 Web management

CMake embeds the [MoonBit Wasm-GC dashboard](../../apps/dashboard/switch/main.mbt)
and its browser adapter in the ELF. The Zephyr HTTP server listens on
10.0.2.15 on a sixth virtio interface and the configurable LAN address.
QEMU forwards one ephemeral IPv4 loopback port to the guest. Keep
the lab private. HTTP is plaintext and has no login. The request header
and host checks do not authenticate local processes.

Use Node.js, Chrome and the locked Playwright dependency from the
[device tests](../e2e/package.json). From this directory, with the same
build directory as above, run the browser test.

```sh
(cd ../e2e && npm ci --ignore-scripts --no-audit)
moon run ../../tools/e2e.mbtx -- switch-web "$out/zephyr/zephyr.elf"
```

The [test](../e2e/host/zephyr/switch_test.mbt) runs English desktop and Simplified Chinese
mobile workflows. It checks the UI against five independent Ethernet peers.
The offline and stale-edit checks deliberately produce a disconnected request
and HTTP 409 in each locale. To explore manually, start a fresh guest and
open the printed loopback URL. Stop it with Ctrl+C.

```sh
moon run ../../tools/e2e.mbtx -- switch-web "$out/zephyr/zephyr.elf" --serve
```

Choose a port, edit its mode and membership, then start a trial. A trunk accepts
up to eight distinct tagged VLANs in this lab UI. PVID 0 selects tagged-only
operation. Port indicators show administrative state. The page fetches a
snapshot about once per second, including the nonexpired MAC table and
64-bit counters. A background refresh preserves the selected port's draft.
Reload discards that draft and reads the last received configuration.
After a conflict, wait for a fresh snapshot before reloading. Writes apply
to one port or the LAN services and are never replayed on reconnect. Confirm to keep the change.
Refresh after reboot to get the new boot revision.

The binary API uses network byte order. GET /switch returns a four-byte
revision, five 64-byte port records and 64 ten-byte MAC records followed by the P10 profile blocks. The port
record starts with flags, PVID and eight tagged slots as 16-bit words,
then four management bytes and the five 64-bit counters described above.
A MAC record has a 16-bit port (zero if unused), a 16-bit VID and six
address bytes. Port edits to POST /switch use 24 bytes with the revision,
one-byte port, one-byte flags (trunk, enabled, isolated in bits 0–2),
16-bit PVID and eight zero-padded 16-bit tagged slots. A successful write
returns the updated snapshot. Both methods require X-OpenLepus set to
switch. A switch lock serializes snapshots, changes and forwarding.

## P6 Confirmation and recovery

A change takes effect immediately. Confirm within 15–16 seconds or revert
early. Zephyr checks the deadline even when the browser disconnects.
Only one trial can run at a time. An expired or stale request returns 409.
A failed save returns 503. Retry, revert or let the deadline expire. Recovery
discards learned MAC entries. Counters survive a live rollback and reset
on boot.

In the snapshot, offsets 24 and 26 hold the remaining seconds and outcome
as 16-bit words (0 initial or trying, 1 saved, 2 restored, 3 save failed).
Offsets 88 and 152 indicate whether a saved configuration exists and which
port or profile is on trial (zero when idle). To finish, send the current revision,
port zero, action 1 to confirm or 2 to revert and 18 zero bytes.

Manual mode reuses a disposable 64 MiB switch-pflash.raw beside the ELF.
Keep it private and stop the guest before moving the file. The QEMU virt
second CFI bank holds two 256 KiB erase blocks. Each confirmation writes
the inactive block with a 212-byte image including the [record](../../libs/model/switching/record.mbt)
for five ports, network settings, generation, CRC32 and a
final commit marker. Boot selects the highest valid generation or uses
defaults if neither record validates. Unconfirmed changes stay in RAM.

The browser test uses separate temporary media. It checks cold boots,
power loss during a trial, timeout with no browser, missing commit markers,
CRC damage and recovery after a later save. The lab UART command F injects
a partial write on the next save to exercise the error path. These tests
cover emulated flash only. Board-specific erase behavior, power failure
and endurance still need hardware validation.

## P7 DHCPv4 on the data ports

The browser test above first runs an [independent DHCP client](../e2e/host/zephyr/dhcp_test.mbt)
over the five Ethernet socket pairs. It boots a fresh guest before the UI
checks. No host network configuration or external DHCP provider is needed.

The guest links the [OpenLepus MoonBit DHCP engine](../../libs/model/service/dhcp/ethernet.mbt)
and uses Zephyr uptime in seconds. The lab server answers untagged traffic
on enabled ports with the management PVID. Its default address is 192.0.2.1/24 and its MAC is
02:00:00:00:07:01. ARP requests for this address support unicast renewal.
Replies go back through the ingress port. The sixth management interface
stays separate. The default four-address pool spans 192.0.2.100 through 192.0.2.103
with a maximum lease of 60 seconds. It advertises the local DNS server and no router.

The test checks a damaged IPv4 header, DISCOVER/OFFER and REQUEST/ACK,
ARP, unicast renewal, NAK for an occupied address, pool exhaustion, RELEASE,
reuse after expiry, a disabled port and a different VLAN. It reads replies
from the wire without inspecting the lease table.

This single-LAN fixture uses the synchronous engine without conflict probes.
Leases live in RAM and reset at boot. Use only disposable clients on the
isolated lab links. Flash stores settings only.

To run only the DHCP and DNS checks with the same build and Node dependencies,
use the following command from this directory. It skips Chrome.

```sh
moon run ../../tools/e2e.mbtx -- switch-web "$out/zephyr/zephyr.elf" --dhcp-only
```

## P8 Offline DNS on the data ports

By default the guest advertises 192.0.2.1 via DHCP option 6. On enabled ports
with PVID 1, the [MoonBit adapter](../../platform/rtos/zephyr/dns.mbt) accepts untagged unicast
IPv4 UDP queries to that address on port 53 from the directly attached
192.0.2.0/24 subnet. It validates packet lengths and checksums, rejects
fragments and IP options, and passes the DNS payload to the
[shared local resolver](../../libs/model/service/dns/dispatch.mbt).
Responses carry both IPv4 and UDP checksums.

The static A record for openlepus.test points to 192.0.2.1 with a 30-second
TTL. An AAAA query for that name gets an empty successful answer. Missing
names under .test return NXDOMAIN. External names are refused. This fixture
has no upstream, recursion, TCP DNS or lease-derived names. The HTTP
management service also accepts requests on this LAN address. The
sixth interface remains available for recovery.

The [wire client](../e2e/host/zephyr/dns_test.mbt) uses the DNS address from the
DHCP ACK and the MAC from ARP. It verifies mixed-case lookup, answer
bytes, TTL, negative answers, malformed questions, transport checksums,
source and destination filtering, disabled ports and VLAN isolation.
The P7 command with --dhcp-only runs these checks without Chrome.

MoonBit hash initialization uses Zephyr's random API. The QEMU board
uses a test random source suitable only for this isolated experiment.

## P9 LAN management and service configuration

Run the [network test](../e2e/host/zephyr/network_test.mbt) with the P5 Chrome
dependencies and the same ELF. This test uses its own temporary flash.

```sh
moon run ../../tools/e2e.mbtx -- switch-web "$out/zephyr/zephyr.elf" --network-only
```

The wire client uses a socket pair on P1 to fetch the HTML, Wasm and
management API over TCP. Chrome edits settings over the independent
loopback recovery link. No TAP or host route is required. The default
LAN name is openlepus.test. The guest serves plaintext HTTP on port 80.
Use disposable isolated clients only. There is no authentication.

In the first profile, keep a static address in 192.0.2.0/24
or obtain an address in that subnet from a DHCP server on P1. Automatic
mode turns off that profile’s DHCP server. The DHCP client uses the
untagged management VLAN. P1 must be enabled and have
the matching PVID for automatic addressing. The fixed recovery link is
independent of these settings. DNS serves the current address under the
configured lowercase label plus .test. The guest advertises that address
via DHCP option 6 only when DNS is enabled.

The pool must exclude the static address and contain one to 100 hosts.
Lease durations range from 8 through 65535 seconds. Active leases appear
with the client MAC and remaining time. A pool edit preserves active
leases in RAM. Reboot clears leases and reacquires an automatic address.
The lab has no routed management, upstream DNS or address conflict probes.

A network trial shares the port trial deadline. If the LAN connection
drops, reconnect at the new address and confirm, use the independent
recovery page or wait 16 seconds for rollback. Automatic mode must have
an address before confirmation. Legacy version 2 images store network and
port settings. A valid version 1 image restores the old ports and default
network settings until the next confirmation.

The [MoonBit service controller](../../platform/rtos/zephyr/network.mbt) handles configuration,
trial records and DHCP client state. [lan.c](../../platform/rtos/zephyr/lan.c) feeds admitted TCP
traffic into a Zephyr virtual interface and returns replies through the
ingress peer. Retiring TCP connections can temporarily retain an old IP
in the stack. Admission always checks the currently selected LAN address.

## P10 Independent VLAN services

Use the same build, Chrome and Node dependencies as P9. Run the
[multi-VLAN test](../e2e/host/zephyr/vlans_test.mbt) from this directory.

```sh
moon run ../../tools/e2e.mbtx -- switch-web "$out/zephyr/zephyr.elf" --vlans-only
```

The [packet helpers](../../libs/model/packet/) check IPv4 length, fragmentation,
TTL, protocol and checksums on borrowed views. DHCP accepts IPv4 options
and transmits with the UDP checksum omitted. DNS requires a 20-byte IP
header and sends a UDP checksum, encoding a computed zero as 0xffff.
Both receivers check nonzero UDP checksums. VLAN selection, destination
admission and link padding stay outside the shared validator.

**Management and services** provides four profiles. VLAN 1 starts with
the previous lab settings. The three other slots start disabled with
suggested VLAN IDs 10, 20 and 30 and Web management denied. Select a
profile, set its address and pool, choose services, then try and confirm
the change. Configure port membership separately. The recovery interface
remains reachable even if every profile denies management.

Each enabled profile needs a unique VID and a distinct /24 within
10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16 or 192.0.2.0/24. The recovery
subnet 10.0.2.0/24 is reserved. Only the first slot supports automatic
addressing, on the P9 lab subnet. No traffic is routed between VLANs.

The [MoonBit adapter](../../platform/rtos/zephyr/probe.mbt) selects a profile by admitted tag or
ingress PVID. Local replies preserve the request's tagging. ARP, DHCP
and DNS use the profile address. Web permission gates TCP port 80
independently of DNS and DHCP. A client allowed to manage the switch
can edit all profiles. This lab has no user authentication or per-user
roles. Keep the QEMU links isolated.

Each profile owns a bounded DHCP store. Replacing the VLAN or prefix
starts a fresh store. A trial retains the previous store until confirmation
or rollback. The lease view follows the selected profile. Confirmed
version 3 flash records include four 22-byte configurations. Version 1
and 2 records recover with the extra profiles disabled.

The test uses P1–P4 as access ports and P5 as a tagged trunk. It checks
independent grants for the same MAC, local DNS and management policy,
duplicate rejection, cold boot and rollback. A separate capacity pass
binds 100 clients per VLAN, checks each full pool and reads all 400
leases through the snapshot and the four Web views. This measures
concurrent lease occupancy, not concurrent request throughput.

### Lab API

GET /switch returns 5860 bytes. The original 964-byte prefix is followed
by four 1224-byte profile blocks. Each block starts with 19 configuration
bytes (flags, host octet, pool endpoints, label length, 16-bit lease
seconds, 16-bit VID and ten zero-padded ASCII label bytes). Flag bits
0–4 mean DHCP server, DNS, DHCP client, deny management and disabled.
Offset 19 holds the active host octet, 20–22 the subnet prefix and 23
a reserved byte. The remaining 100 slots each contain IPv4, six MAC
bytes and 16-bit remaining seconds. Empty entries are zero.

POST a network trial with the current four-byte revision, selector 6–9,
the 19 configuration bytes, three prefix bytes and a zero byte. Port edits,
confirmation and revert retain the P6 24-byte format. Reload the bundled
dashboard after upgrading because the snapshot and profile edit sizes
changed.
