# Zephyr two-port feasibility probe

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
timeout -k 2 8 "$out/clients" "$out/zephyr/zephyr.elf"
```

## Reading the result

The harness exits zero only after the following checks. It then terminates
QEMU with SIGTERM. A timeout or missing marker fails the run.

- P0 reaches the application on the serial console.
- P1 uses the SDK runtime with a 64 KiB Zephyr system heap. The guest
  verifies 10,000 array results and checks live requested bytes after
  every call. The observed 10,000 allocations and frees left zero bytes
  live with a 1,032-byte peak. This excludes allocator overhead, network
  buffers, stacks and other Zephyr memory. The linker reported 516 KiB
  RAM usage for the image.
- P2 gives each virtio-net device its own Unix socket pair. The host
  represents two clients with distinct MACs. The MoonBit gate rejects
  the first 80-byte frame. After the guest confirms the drop, the peer
  must remain quiet for 100 ms. The gate then permits A to B (60 bytes)
  and B to A (1,514 bytes). Both receivers compare every byte including
  the Ethernet header. Sizes exclude FCS and QEMU framing.

This fixture wraps net_recv_data before local MAC filtering and queues
up to four packets for the main thread. MoonBit chooses the opposite port
and C calls the Zephyr Ethernet driver. This tests serialized forwarding
only. It bypasses the normal IP receive path and does not exercise a
management endpoint, MAC learning, VLANs, throughput or hardware offload.
Keep the image confined to the lab. The build uses test randomness and
reports an RWX load segment and ignored LLVM debug metadata.
