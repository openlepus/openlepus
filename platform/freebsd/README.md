# FreeBSD ARM64 Router lab

Run only in a disposable, single-user QEMU guest. The [startup script](lab/start)
changes interfaces, forwarding and PF. The [activation script](lab/activate)
replaces the PF ruleset and flushes states, so existing flows can break.
Do not install these scripts on an existing router.

For this experimental guest, open `https://10.42.0.1/` on the isolated LAN. Anyone
who can reach the dashboard can read and change settings without signing in.
Verify the guest certificate before use. Keep the WAN block on TCP 443.

The guest has three fixed /24 plans with gateways 10.42.0.1, 10.43.0.1
and 10.44.0.1 on vtnet0. The [BPF adapter](workers.c) uses the lab LAN MAC
52:54:00:12:34:56. WAN is 198.51.100.1/24 on vtnet1. The dashboard shows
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
objects and static libraries. Install Bash 4.4+, GNU findutils, GNU patch,
Clang, LLD and OpenSSL. Run from the checkout root.

```bash
bash platform/freebsd/build.sh
file _build/freebsd/root/{router,dhcpd,dnsd}
```

The [compiler driver](build.sh) replays the pinned LLVM build plan.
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
curl, BusyBox with verbose httpd logging, ISC dhclient, Node, Chrome and
the tests/e2e dependencies.
Enable unprivileged user namespaces and TUN/TAP. Set REPO to the absolute
checkout path, MAKEFS to its executable path, and CHROME to Chrome.
Export these variables. In the fresh scratch directory, link the test runner where the verification script expects it, then prepare the guest and start the lab.

```bash
mkdir -p tests/e2e
ln -s "$REPO/tests/e2e/tool-tests" tests/e2e/tool-tests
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
