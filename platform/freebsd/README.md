# FreeBSD ARM64 Router lab

Run only in a disposable, single-user QEMU guest. The [startup script](lab/start)
changes interfaces, forwarding and PF. The [activation script](lab/activate)
replaces the PF ruleset and flushes states, so existing flows can break.
Do not install these scripts on an existing router.

For the 0.0.1 demo, open `https://10.42.0.1/` on the isolated LAN. Anyone
who can reach the dashboard can read and change settings without signing in.
Verify the guest certificate before use. Keep the WAN block on TCP 443.

| Process | Responsibility |
| --- | --- |
| `ROLE=1 /router` | httpd binds HTTPS, registers its PID, drops to UID/GID 65534 and serves HTTP/2 and HTTP/1.1 on the current LAN address. |
| `ROLE=2 /router` | Manager serves pages and events and sends wired changes to the controller. |
| `ROLE=3 /router` | Network Controller owns the [30-second trial](router/lan.mbt), address, PF rules and worker replacement. |
| `/dhcpd` and `/dnsd` | Serve the current LAN with a .100–.150 pool and local router and WAN names over UDP/TCP DNS. |

[Staging](stage.sh) selects shared MoonBit sources without rewriting them.
These include the Linux Unix socket channel, HTTP admission and proxy,
Dashboard assets and event handling, and the trial model. Both platforms
import the [DHCP worker](../../apps/daemons/internal/dhcp_worker/) and
[DNS server](../../apps/daemons/dnsd/server/) as complete packages. The
[DHCP adapter](dhcpd/adapter.mbt) owns BPF frames, conflict observations
and checkpoint writes. The [DNS adapter](dnsd/adapter.mbt) supplies the
clock and local records. It omits the Linux lease subscription.

The [IPC adapter](ipc.c) signals kqueue
listener readiness through a socket pair. RawFdStream handles connected
Unix streams. Both ends compare LOCAL_PEERCRED UID, GID and PID with
the expected role and its live record lock. This checks identity at
connection time and does not pin a process across PID reuse. The web socket
carries the shared management protocol. On the controller socket, S reads
a trial snapshot and C carries one framed change and its reply.
Both routers import the [management package](../../apps/manager/management/)
for request framing, bounded bodies, assets, origin checks on event requests
and subscription cancellation. Platform adapters own changes and diagnostics.
Preboot HTTP runs independently of the Unix socket channel.

The guest has three fixed /24 plans with gateways 10.42.0.1, 10.43.0.1
and 10.44.0.1 on vtnet0. The [BPF adapter](workers.c) uses the lab LAN MAC
52:54:00:12:34:56. WAN is 198.51.100.1/24 on vtnet1. The Dashboard shows
the lab plan and trial state without live traffic or lease collection.
There is no upstream DNS, automatic process supervision or physical board
support here. Manager can restart during a trial. Rollback requires the
controller to run. Confirmations and per-subnet leases live in /run tmpfs.

## Build on Linux

Select the [pinned nightly](../../docs/development.md#moonbit-nightly)
and prepare the project's private LLVM core once with
`bash tools/prepare-llvm.sh "$MOON_TOOLCHAIN_ROOT"` using a fresh absolute
output path. Export MOON_TOOLCHAIN_ROOT and FREEBSD_SYSROOT. The latter
must point to a FreeBSD 14.4 ARM64 base tree with usr/include, startup
objects and static libraries. Install Python 3, GNU patch, Clang, LLD and
OpenSSL. Run from the checkout root.

```bash
bash platform/freebsd/build.sh
file _build/freebsd/root/{router,dhcpd,dnsd}
```

The [compiler driver](compile.py) replays the pinned LLVM build plan.
The [runtime patch](runtime.patch) adapts a temporary SDK copy for kqueue,
sockets and file metadata. CI checks staged formatting and types.
Cross-linking and the guest lab require separate local inputs.

Generate a fresh TLS certificate and key after each build. Keep all files private.

```bash
umask 077
etc=_build/freebsd/root/etc
mkdir -p "$etc"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
  -days 2 -subj /CN=router -addext subjectAltName=IP:10.42.0.1,IP:10.43.0.1,IP:10.44.0.1 \
  -keyout "$etc/admin.key" -out "$etc/admin.crt"
```

## Verify with an independent LAN client

Use a mode 0700 Linux scratch directory with a fresh extracted FreeBSD 14.4
ARM64 guest tree in `root/` and a matching EFI boot disk at `../esp.img`.
Use a minimal tree that fits a 192 MiB UFS image. Include the kernel,
pf.ko, rescue utilities, ifconfig, pfctl, /bin/sh and required libraries.
Create dev, tmp and etc directories. Set these loader.conf entries.

```text
autoboot_delay="-1"
boot_single="YES"
vfs.root.mountfrom="ufs:/dev/vtbd1"
console="comconsole"
```

Install QEMU virt with EDK2, makefs, util-linux, iproute2, socat, dig,
curl, BusyBox with udhcpc, Node, Chrome and the tests/e2e dependencies.
Enable unprivileged user namespaces and TUN/TAP. Set REPO to the absolute
checkout path, MAKEFS and BUSYBOX to executable paths, and CHROME to Chrome.
Export these variables. In the scratch directory run

```bash
bash "$REPO/tests/freebsd/prepare.sh"
bash netlab
```

In another terminal in that directory run
`bash "$REPO/tests/freebsd/verify.sh"` with the same environment.
The [lab](../../tests/freebsd/netlab) isolates the LAN client and WAN
server in network namespaces. The [checks](../../tests/freebsd/verify.sh)
exercise wrong peers and duplicate ownership. The [browser](../../tests/e2e/host/freebsd/router_test.mbt)
changes to 10.43, confirms after a Manager restart, tries 10.44 and leaves
Manager down across expiry. It reacquires DHCP, checks DNS and reaches WAN
at each step. The WAN server must observe the translated source. Finally
the same page must recover events after another Manager restart.
Stop QEMU with Ctrl+C and discard the scratch directory, credentials and
captures. The guest media and credentials are never repository inputs.
