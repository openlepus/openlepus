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
cmake -S . -B "$out" -GNinja -DBUILD_VERSION=v4.3.0 -DBOARD=qemu_cortex_a53
ninja -C "$out" -j8
cc -Wall -Wextra -Werror clients.c -o "$out/clients"
timeout -k 2 16 "$out/clients" "$out/zephyr/zephyr.elf"
```

## Reading the result

The harness exits zero only after the following checks. It then terminates
QEMU with SIGTERM. A timeout or missing marker fails the run.

- P0 reaches the application on the serial console.
- P1 checks 10,000 array results and balanced allocations using the
  SDK runtime on the 64 KiB Zephyr system heap. The switch, frame and management buffers
  retain 10,152 requested bytes across this probe. Peak requested bytes
  were 11,184. These figures exclude allocator overhead, network buffers
  and stacks. The linker reported 792 KiB of RAM for the image.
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
10.0.2.15 on a sixth virtio interface. Only this interface enters the IP
stack. QEMU forwards one ephemeral IPv4 loopback port to the guest. Keep
the lab private. HTTP is plaintext and has no login. The request header
and host checks do not authenticate local processes.

Use Node.js, Chrome and the locked Playwright dependency from the
[device tests](../e2e/package.json). From this directory, with the same
build directory as above, run the browser test.

```sh
(cd ../e2e && npm ci --ignore-scripts --no-audit)
node ../e2e/switch-web.mjs "$out/zephyr/zephyr.elf"
```

The [test](../e2e/switch-web.mjs) runs English desktop and Simplified Chinese
mobile workflows. It checks the UI against five independent Ethernet peers.
The offline and stale-edit checks deliberately produce a disconnected request
and HTTP 409 in each locale. To explore manually, start a fresh guest and
open the printed loopback URL. Stop it with Ctrl+C.

```sh
node ../e2e/switch-web.mjs "$out/zephyr/zephyr.elf" --serve
```

Choose a port, edit its mode and membership, then apply. A trunk accepts
up to eight distinct tagged VLANs in this lab UI. PVID 0 selects tagged-only
operation. Port indicators show administrative state. The page fetches a
snapshot about once per second, including the nonexpired MAC table and
64-bit counters. A background refresh preserves the selected port's draft.
Reload discards that draft and reads the last received configuration.
After a conflict, wait for a fresh snapshot before reloading. Writes apply
to one port, are never replayed on reconnect and last only until reboot.
Refresh the browser after reboot because revision numbers restart.

The binary API uses network byte order. GET /switch returns a four-byte
revision, five 64-byte port records and 64 ten-byte MAC records. The port
record starts with flags, PVID and eight tagged slots as 16-bit words,
then four reserved bytes and the five 64-bit counters described above.
A MAC record has a 16-bit port (zero if unused), a 16-bit VID and six
address bytes. POST /switch accepts exactly 24 bytes with the revision,
one-byte port, one-byte flags (trunk, enabled, isolated in bits 0–2),
16-bit PVID and eight zero-padded 16-bit tagged slots. A successful write
returns the updated snapshot. Both methods require X-OpenLepus set to
switch. A switch lock serializes snapshots, changes and forwarding.
