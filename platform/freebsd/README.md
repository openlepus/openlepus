# FreeBSD ARM64 guest

This experimental target serves the Router dashboard over HTTPS on guest
`127.0.0.1:443`. Use a disposable, single-user VM with an isolated network.
The process requires guest root privileges. Keep the management port on
loopback and reserve `10.42.0.0/24` for the lab.

The [trial controller](router/lan.mbt) accepts only changes between
`10.42.0.1`, `10.42.0.2` and `10.42.0.3` with the default /24 plan.
The [FreeBSD adapter](guest.c) changes an IPv4 alias on `lo0` and reads it
back with `getifaddrs`. Address replacement can briefly leave the alias
absent. HTTPS stays on the separate management loopback address. The test
does not demonstrate reconnection through a changed LAN address.

The dashboard shares the wired editor with Linux. Its WAN and pool defaults
are model inputs. The target has no WAN traffic or lease collector, physical
Ethernet, wireless, forwarding, DHCP/DNS workers or firmware controls.
Unsupported changes are rejected. Available memory estimates free plus
inactive pages.

## Build on Linux

Select the [pinned nightly](../../docs/development.md#moonbit-nightly).
Install Python 3, GNU patch, Clang and LLD. Supply an ARM64 FreeBSD 14.4
sysroot from a verified base distribution with `usr/include` and `usr/lib`
(including startup objects and static libraries). Set `FREEBSD_SYSROOT`
to its absolute root. From the checkout root run

```bash
bash platform/freebsd/build.sh
file _build/freebsd/root/router
```

This build selects the stock SDK bundle even when a private Linux core is active.
The result is a static AArch64 FreeBSD executable and a `www` directory.
The build produces a filesystem overlay. Bring your own bootable FreeBSD
guest and never unpack this overlay over the host root.

[Staging](stage.sh) selects the shared httpd packages and supplies a
FreeBSD channel in an isolated Moon workspace. CI checks formatting and
types with `bash platform/freebsd/stage.sh`. The [compiler driver](compile.py)
uses the pinned CLI's build plan and LLVM target triple. The [runtime
patch](runtime.patch) applies to temporary SDK sources under
`_build/freebsd` only. It selects kqueue, adapts socket options and
implements handle-based file metadata for asset reads. Path-based stat
and general FreeBSD runtime compatibility remain outside this subset.

## Provision a disposable guest

Generate a fresh lab password, self-signed certificate and admin entry
on the build host. Keep the password file off the guest. Do this after
each build because the overlay is recreated.

```bash
umask 077
etc=_build/freebsd/root/etc
mkdir -p "$etc"
openssl rand -hex 16 >_build/freebsd/password
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
  -days 2 -subj /CN=localhost -addext subjectAltName=IP:127.0.0.1 \
  -keyout "$etc/admin.key" -out "$etc/admin.crt"
printf 'admin:%s\n' "$(openssl passwd -6 -stdin <_build/freebsd/password)" >"$etc/admin.users"
```

Install the overlay's `router`, `www` and three `etc/admin.*` files under
the guest root with root ownership. Require mode 0600 for the key and
password hash. Start with a fresh writable temporary filesystem, a
hostname and the usual IPv4 loopback address. Launch `/router` in the
guest. Keep the process running for the entire trial. A process exit
interrupts the timer. The next launch restores the last confirmation
from `/tmp/openlepus/confirmed` if the temporary filesystem survives.
Reboot persistence and independent rollback supervision are not provided.

## Verify the trial

Forward host `127.0.0.1:28443` to guest `127.0.0.1:443` over a private
tunnel. A forward to a guest Ethernet address will not reach this listener.
Use only a fresh guest starting at `10.42.0.1`. With `CHROME` pointing to
a local Chrome executable, run

```bash
npm ci --prefix tests/e2e
FREEBSD_PASSWORD_FILE=_build/freebsd/password node tests/e2e/freebsd-router.mjs
```

The [browser test](../../tests/e2e/freebsd-router.mjs) accepts the lab
certificate, confirms .2, tries .3 and replays the stale confirmation.
Expect HTTP 409 and a return to .2 after 30 guest seconds. A new English
session repeats the rollback. Independently inspect `/sbin/ifconfig lo0`
in the guest during each stage. The management address must remain
127.0.0.1 throughout.

The BPI-R3 QEMU experiment used FreeBSD 16-CURRENT at `29168dee2841`,
a modified emulator with SD DMA completion, adjusted device-tree clocks
and a serial tunnel. These external lab prerequisites are not bundled.
No physical BPI-R3 boot or Ethernet operation has been verified.
