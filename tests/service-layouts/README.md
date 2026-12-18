# Linux service layout controls

Use the [Linux launch contract](../../docs/service-management.md) to compare three executable maps and two supervisors. All six layouts run the real controller, manager and HTTPS worker. They use combined dnsmasq for DHCP and DNS. The two **fixture** workers advance private progress counters. They never bind service sockets, own leases or publish service health. This experiment covers executable dispatch and process lifetime. It cannot establish fault isolation or performance for future protocol implementations.

## Role matrix

| Role | Separate | Family | Single | UID and GID |
| --- | --- | --- | --- | ---: |
| PID 1 | `/init` | `/init` | `/init` | 0 |
| `network` | `/sbin/lepus-network` | `/sbin/lepus-net` | `/sbin/lepus` | 0 |
| `manager` | `/sbin/lepus-manager` | `/sbin/lepus-system` | `/sbin/lepus` | 0 |
| `httpd` | `/sbin/lepus-manager` | `/sbin/lepus-system` | `/sbin/lepus` | 65534 |
| `dhcpd` fixture | `/sbin/lepus-dhcpd` | `/sbin/lepus-net` | `/sbin/lepus` | 65532 |
| `dnsd` fixture | `/sbin/lepus-dnsd` | `/sbin/lepus-net` | `/sbin/lepus` | 65533 |

PID 1 starts the controller and manager in every image. In `separate`, `family` and `single` the network controller supervises both fixtures. In `separate-init`, `family-init` and `single-init` it requests them from PID 1. The last layout implements Plan D. Compare across a row of this matrix with the parent held constant. Compare a layout with its `-init` partner to change supervision while keeping the same binaries.

All layouts have the same init ELF. The [launcher](../../apps/init/roles/) reads the image's read-only `/etc/lepus-layout`. Each child inherits `NoNewPrivs`. The controller, manager and fixtures receive only the role name. The controller also starts the manager executable with `httpd` and the active LAN address. This worker drops supplementary groups and switches to `nobody` before reporting readiness. [Dispatch](../../services/linux/roles/) checks the allowed role, image, parent and launch context before claiming one lock per role. Each fixture clears its groups, drops to its own ID and arms a parent-death signal. A lone role string or a link to an ELF cannot select a different launch plan.

The controller enables the fixtures after wired readiness. Each supervisor waits for its exact foreground child, then retries after 2, 4 and at most 8 seconds. Ten seconds of service resets the delay. PID 1 drains its direct children before reboot. The controller's exit retires both fixtures. PID 1 reaps adopted children. Management restarts leave the controller, its trial deadline and packet forwarding intact.

The [WAN client](../../apps/network/wan_client.mbt) calls back into the controller ELF. Only the marked BusyBox callback path accepts lease events. Its inherited pipe belongs to that discovery session. Closing the retired reader prevents a delayed event from reaching a new session.

## Real provider check

The `providers`, `providers-dns` and `providers-native` boot archives select `single` and a dedicated [multi-call entry](../../apps/network/providers/). Each uses the same init and one service ELF for network, management, HTTPS and the selected real LAN workers. In `native` the controller launches `/sbin/lepus httpd`, `/sbin/lepus dhcpd` and `/sbin/lepus dnsd` as separate processes. The [observer](../service-observer/census.mbt) checks each command independently and reports the protocol keys `https`, `dhcp` and `dns` in snapshots. The [role contract](../../docs/service-management.md#shared-service-executable-with-real-lan-dhcp) describes privileges and ownership. After preparing the archives below, run all three profiles.

```sh
for profile in dhcp dns native; do
  OPENLEPUS_SERVICES=$profile node --test tests/service-layouts/providers.test.mjs
done
```

The client acquires a lease, checks identifier handling for the selected provider, resolves the gateway by ARP and checks local DNS over UDP. With MoonBit DNS, an ARM64 client also queries its assigned resolver over TCP. The observer checks distinct processes with a shared executable inode, the worker arguments and both provider PID files.

The [recovery check](providers.test.mjs) keeps one client and its lease on the same isolated link. In these profiles the observer accepts snapshots and can interrupt only the selected MoonBit workers. It verifies the process identity before signaling and waits for the old process to be reaped. The client immediately queries DNS after a DHCP exit or renews its lease after a DNS exit. Once the replacement appears, the client must renew the same address and receive the wired DNS TXT answer. Only the interrupted role changes PID. Its executable inode, the other roles and any dnsmasq PID must stay unchanged. Keep these results separate from the six fixture controls.

The `native` profile also checks authenticated HTTPS before and after an `httpd` restart on an isolated loopback forward. Both LAN workers, the manager and the network controller must keep their PIDs and start times.

## Reproduce

Use the [guest build](../../docs/testing.md#build-the-guests) including the lab images, QEMU and Chrome. Use a fresh build directory and leave `OPENLEPUS_SERVICES` unset. Run from the repository root.

```sh
moon -C tests/service-observer test --deny-warn
moon run tools/build.mbtx -- arm64 layouts
node tests/service-layouts/prepare.mjs
node --test tests/service-layouts/archives.test.mjs
bash tests/service-layouts/sizes.sh
for layout in separate family single separate-init family-init single-init; do
  OPENLEPUS_LAYOUT=$layout node --test --test-concurrency=2 tests/service-layouts/{lifecycle,wan}.test.mjs
  for cpus in 1 2; do
    OPENLEPUS_LAYOUT=$layout OPENLEPUS_ROUTER_CPUS=$cpus OPENLEPUS_BOOT_RUNS=3 node --test tests/e2e/forwarding.test.mjs
  done
done
```

Each `layouts/<layout>/manifest.json` under the build directory records the kernel, public root, role arguments, parents and ELF hashes. The [archive check](archives.test.mjs) compares all other root entries with the ordinary wired image. Only the local boot archive appends a disposable device identity and the [serial observer](../service-observer/main.mbt). Keep that archive private. The observer starts a separate monitor, then executes the independent `/init` as PID 1. Its command policy has no imports from the services under test. It retries incomplete samples within a bounded window and sends each action once. The [census](../service-observer/census.mbt) checks each executable, its arguments, parent, credentials and start time. The [Linux adapter](../service-observer/linux.c) opens a pidfd. The observer rechecks the start time before signalling and waits for the old process to be reaped. Both guest tools share [startup and sampling](../service-observer/proc/linux.mbt). Only the serial observer links the command handlers.

[Package sizes](sizes.sh) include the kernel, padded gzip root and signatures. Use only the public root, the direct update envelope and a disposable key. Check the signed slot and stream separately. The harness removes the signed copies after measuring them.

The [forwarding check](../e2e/forwarding.test.mjs) starts isolated peers first. Measure the first translated round trip and the network controller's routing checkpoint from each cold start or reboot command. The checkpoint can precede the fixtures. The first complete census after routing, forwarding and the manager listener provides an upper bound on role availability in guest boot milliseconds. Keep it separate from host timings. Record proportional set size (PSS) for the six roles in KiB. Count each process once, including both processes sharing the manager executable. Report dnsmasq and the observer separately. Compare sample counts, medians and ranges for each CPU count and phase.

The [lifecycle check](lifecycle.test.mjs) runs on one and two emulated CPUs. Inspect the snapshots for distinct PIDs, birth times, parent, executable inode, privileges and peer progress. A second controller must exit with status 64. For each fixture interrupt, require reaping, a new instance and a live peer. With PID 1 supervising the fixtures, disable DHCP, replay a stale enable, re-enable, change generation and cancel a pending retry. Check the DNS counter through the guest retry window. Restart management in a pending trial and check both locales, the original ticket and deadline, automatic rollback and translated traffic. The PID in `/run/https.pid` must identify the controller's HTTPS child. Applying and rolling back the trial replace that child. Restarting the manager leaves it running. Reboot during a retry and repeat the forwarding and settings checks.

The [WAN check](wan.test.mjs) defaults to one CPU. Set `OPENLEPUS_ROUTER_CPUS=2` to repeat it with two. It exercises lease acquisition, renewal, loss, controller replacement, reboot and a return to the confirmed static configuration. Check that the manager survives controller replacement and the new controller gets its own HTTPS worker. For the NAK case, move the address pool on the same server. Require the client's receipt, revocation in the dashboard feed before the original deadline, the new Linux lease and a forwarded reply from the new address. Allow several minutes for the lease timers.

To return to separate executables, boot the `separate` control. To leave the experiment, boot the ordinary `wired/boot.cpio` with `rdinit=/init` and no layout selector. The lab and installed boot paths keep their ordinary providers and executables.
