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

The [Ethernet clients](clients.c) check learning, forwarding, VLAN membership and port isolation across five independent links. Missing serial markers, unexpected frames or a timeout fail the test. The [portable switch rules](../../libs/model/switching/) also run on LLVM and Wasm-GC.

## Management and recovery

Keep the [experimental image](../../platform/rtos/) isolated. HTTP is plaintext with no login. Anyone with management access can edit all profiles. The guest uses test randomness and emulated flash. It has no upstream DNS or inter-VLAN routing.

Use Node.js and Chrome. From this directory, keep the same shell and build directory. Run the [host suite](../e2e/host/zephyr/) directly with the absolute path to the ELF.

```sh
(cd ../e2e && npm ci --ignore-scripts --no-audit)
export OPENLEPUS_SWITCH_ELF="$out/zephyr/zephyr.elf"
OPENLEPUS_SWITCH_MODE="" moon -C ../e2e/host test zephyr --target native --deny-warn
```

Set `OPENLEPUS_SWITCH_MODE` in the last command to select a focused check.

| Mode | What to expect |
| --- | --- |
| Empty | DHCP and local DNS, desktop and mobile port edits, rollback with the browser closed and recovery from damaged or incomplete saves |
| `--dhcp-only` | [DHCP](../e2e/host/zephyr/dhcp_test.mbt) and [DNS](../e2e/host/zephyr/dns_test.mbt) without Chrome |
| `--network-only` | [LAN configuration](../e2e/host/zephyr/network_test.mbt), automatic addressing and management access from a data port |
| `--vlans-only` | [Four VLAN profiles](../e2e/host/zephyr/vlans_test.mbt) with independent leases, DNS and Web access policy. Filling 100 leases per VLAN checks capacity only. |
| `--serve` | Open the printed loopback URL. Stop with Ctrl+C. This mode reuses private `switch-pflash.raw` beside the ELF. Automated runs use disposable media. |

Port membership and service profiles are configured separately. Each enabled profile needs a unique VLAN ID and a distinct private /24 or 192.0.2.0/24. Reserve 10.0.2.0/24 for the independent recovery link. Only the first profile supports automatic addressing on 192.0.2.0/24. It requires an enabled P1 with the matching PVID and disables that profile’s DHCP server.

Try one change at a time. Confirm before the displayed deadline or let the guest restore the previous settings. Confirmed settings survive reboot. Leases and learned MAC addresses do not. Reload the bundled dashboard after changing the image.

These tests cover serialized software forwarding in QEMU. Physical switches, loops, throughput, hardware offload and flash endurance remain unverified.
