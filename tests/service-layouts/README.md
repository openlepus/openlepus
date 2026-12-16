# Linux service layout controls

Run the same wired image with two experimental launch layouts. Both use combined dnsmasq for real DHCP and DNS, nginx for HTTPS, the real controller and the real manager. The two **fixture** workers advance private progress counters. They never bind service sockets, own leases or publish service health. This experiment covers executable dispatch and process lifetime. It cannot establish fault isolation or performance for future protocol implementations.

## Role matrix

| Role | Parent | Separate | Family | UID and GID |
| --- | --- | --- | --- | ---: |
| PID 1 | Kernel | `/init` | `/init` | 0 |
| `network` | PID 1 | `/sbin/lepus-network` | `/sbin/lepus-net` | 0 |
| `manager` | PID 1 | `/sbin/lepus-manager` | `/sbin/lepus-system` | 0 |
| `dhcp` fixture | network | `/sbin/lepus-dhcp` | `/sbin/lepus-net` | 65532 |
| `dns` fixture | network | `/sbin/lepus-dns` | `/sbin/lepus-net` | 65533 |

Both images have identical init and manager ELFs. The [launcher](../../apps/init/roles/) reads the image's read-only `/etc/lepus-layout`. Each child gets its role as the only argument after the executable name and inherits `NoNewPrivs`. [Dispatch](../../services/linux/roles/) checks the allowed role, image, parent and launch context before claiming one lock per role. Each fixture clears its groups, drops to its own ID and arms a parent-death signal. A lone role string or a link to an ELF cannot select a different launch plan.

The controller starts the fixtures after wired readiness. Each supervisor waits for its exact foreground child, then retries after 2, 4 and at most 8 seconds. Ten seconds of service resets the delay. PID 1 drains its direct children before reboot. The controller's exit retires both fixtures. PID 1 reaps adopted children. Management restarts leave the controller, its trial deadline and packet forwarding intact.

The [WAN client](../../apps/network/wan_client.mbt) calls back into the controller ELF. Only the marked BusyBox callback path accepts lease events. Its inherited pipe belongs to that discovery session. Closing the retired reader prevents a delayed event from reaching a new session.

## Reproduce

Use the [guest build](../../docs/testing.md#build-the-guests) including the lab images, QEMU and Chrome. Use a fresh build directory and leave `OPENLEPUS_SERVICES` unset. Run from the repository root.

```sh
moon run tools/arm64.mbtx -- "$(command -v moon)" layouts
node tests/service-layouts/prepare.mjs
node --test tests/service-layouts/archives.test.mjs
for layout in separate family; do
  OPENLEPUS_LAYOUT=$layout node --test --test-concurrency=2 tests/service-layouts/{lifecycle,wan}.test.mjs
done
```

Each `layouts/<layout>/manifest.json` under the build directory records the kernel, public root, role arguments, parents and ELF hashes. The [archive check](archives.test.mjs) compares all other root entries with the ordinary wired image. Only the local boot archive appends a disposable device identity and the [serial observer](observer.c). Keep that archive private. The observer starts a separate monitor, then executes the independent `/init` as PID 1.

The [lifecycle check](lifecycle.test.mjs) runs on one and two emulated CPUs. Inspect the snapshots for distinct PIDs, birth times, parent, executable inode, privileges and peer progress. A second controller must exit with status 64. For each fixture interrupt, require reaping, a new instance and a live peer. Restart management in a pending trial and check both locales, the original ticket and deadline, automatic rollback and translated traffic. Reboot during a retry and repeat the forwarding and settings checks.

The [WAN check](wan.test.mjs) defaults to one CPU. Set `OPENLEPUS_ROUTER_CPUS=2` to repeat it with two. It exercises lease acquisition, renewal, loss, controller replacement, reboot and a return to the confirmed static configuration. Check that the manager survives controller replacement. For the NAK case, move the address pool on the same server. Require the client's receipt, revocation in the dashboard feed before the original deadline, the new Linux lease and a forwarded reply from the new address. Allow several minutes for the lease timers.

To return to separate executables, boot the `separate` control. To leave the experiment, boot the ordinary `wired/boot.cpio` with `rdinit=/init` and no layout selector. Neither experiment changes the lab or installed boot path.
