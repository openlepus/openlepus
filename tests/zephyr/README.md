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
timeout -k 2 12 "$out/clients" "$out/zephyr/zephyr.elf"
```

## Reading the result

The harness exits zero only after the following checks. It then terminates
QEMU with SIGTERM. A timeout or missing marker fails the run.

- P0 reaches the application on the serial console.
- P1 checks 10,000 array results and balanced allocations using the
  SDK runtime on the 64 KiB Zephyr system heap. The five-port switch
  retains 1,456 requested bytes across this probe. Peak requested bytes
  were 2,488. These figures exclude allocator overhead, network buffers
  and stacks. The linker reported 544 KiB of RAM for the image.
- P3 exercises the [MoonBit core](../../libs/model/switching/switch.mbt)
  with five independent virtio-net devices. Each has its own Unix
  socket pair. The host sends 34 frames per boot, compares every expected
  copy byte for byte and checks all five sockets for unexpected traffic
  for 60 ms after each exchange. Frame sizes exclude FCS and QEMU framing.
  The learned reply is 1,514 bytes. The initial unknown unicast is 60 bytes.

The guest reports the input port, expected egress mask (bit zero means
port one) and the ingress port's cumulative admitted frames and requested
copies. The harness checks these against its own counters. It covers
unknown unicast, broadcast, multicast, same-port suppression, movement
from port one to four and all 20 directed pairs. The lab expires entries
after three seconds of source inactivity, checked on the next frame.
The client waits four seconds to verify renewed flooding. Use an idle
host so the guest can complete each learning sequence within the interval.

The fixed 64-entry table replaces the least recently seen source on
overflow. Host tests also cover invalid inputs, refresh, the exact expiry
boundary and eviction. Run from the repository root.

```sh
moon test libs/model/switching --target llvm --deny-warn
moon test libs/model/switching --target wasm-gc --deny-warn
```

The C adapter wraps net_recv_data before local MAC filtering and queues
up to four packets. It extracts the MAC addresses, supplies uptime and
sends copies through the Zephyr drivers. MoonBit owns all forwarding
decisions and counters. This fixture exercises serialized frames in a
single untagged broadcast domain. It bypasses the normal IP receive path.
Management, VLANs, loop prevention, throughput and hardware offload remain
untested. Keep the image isolated. The build uses test randomness and
reports an RWX load segment and ignored LLVM debug metadata.
