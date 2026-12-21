# Linux maintenance commands

The maintenance image provides read-only diagnostics as hard links to its shared service executable. Invoke ordinary commands directly, for example `/bin/uptime`, `/bin/ss` or `/bin/ip link`; `/sbin/service status` is a system command. `version` reports the installed system label from `/etc/release`, using the same reader as the dashboard. Missing, unreadable or invalid metadata produces `OpenLepus (release unavailable)`. The legacy `/sbin/lepus <command>` interface remains temporarily available.

These read-only commands run without the manager. Status and memory reuse the dashboard metric definitions. Memory values are bytes, process RSS is KiB and uptime uses whole boot-time seconds. Missing process RSS and unavailable roles appear as a dash. Processes that disappear during collection are skipped. The process list reports known roles only for the canonical service executable and excludes full command lines.

`collect_processes` returns typed process observations and `filesystem_space` returns capacity in bytes independently of CLI formatting. An unreadable or disappearing process is omitted; a missing role is unknown, not proof that the process is not a service. The process snapshot fails rather than returning more than 4096 readable observations. A failed procfs directory read or filesystem query raises instead of reporting an empty or zero result.

On a device, the dashboard requests a process snapshot through the authenticated HTTPS worker. The shared response excludes command lines and environment variables, is limited to one active scan and a two-second deadline, and reports failure as unavailable instead of an empty list. Use the service health checks to verify readiness independently. The host demo does not expose the host process list. Other consumers remain responsible for their own authorization.

On the Linux router, **Network diagnostics → View filesystem space** reads `GET /api/v1/filesystems` through the authenticated manager. It reports total bytes, free bytes including reserved blocks, and bytes available to ordinary users. The endpoint accepts no path argument. It samples `/` and the separate volumes at `/state` and `/data`. An absent, inaccessible or uncovered volume has no reading. Check storage health separately before writing.

The kernel log read preserves the ring and returns at most the latest 256 KiB. Kernel permissions may deny it. The filesystem report defaults to the root mount. Use `df /absolute/path` to inspect a persistent mount or another filesystem. Free bytes and bytes available to unprivileged users are reported separately. Failed readings exit with status 1. Unknown commands or extra arguments retain the service dispatcher's rejection.

Use `status media` for a read-only installation disk sample on installed virtual systems. The command accepts no path or scan options. The authenticated Web system panel reads the same classification through `GET /api/v1/diagnostics/media`. A recognized layout does not verify an image, and an unverified sample can still contain data. Missing, unreadable or unavailable disks and denied access return status 1. Unsupported layouts are a completed observation. Repeat the sample after an update because an observation can become stale.

The commands and maintenance shell share the diagnostic library. Invalid command arguments exit with status 2. Partial WAN callback markers remain subject to service admission and cannot enter diagnostic dispatch. The independent UART checks compare the reported service PIDs and parents with BusyBox observations before and after manager replacement.

This package is Linux-only. Record host execution, ARM64 emulation and board qualification separately.

## Files, service observations and history

Use `ls /proc` to list at most 256 names. Without an argument, ls lists the same directory. cat and tail accept only the fixed kernel sources listed in files.mbt. They exclude credentials, private settings and process environment or command lines. Each read is limited to 64 KiB. tail prints the last 20 lines. File resolution refuses symlinks and non-regular files through Linux openat2. Kernels without this operation report an unavailable reading.

Use `service status` to inspect processes and the controller's existing health observations. A live process alone cannot establish service health. Stale or missing controller state is reported separately. `logs` reads the bounded network and manager journals and reports stale, evicted and dropped history. It excludes operation identifiers.

The existing router and journal readers require the router role and boot-session environment supplied by PID 1. A development login that clears those variables receives an explicit unavailable result. The native login integration must preserve the required device context before these observations can be qualified over UART.

`ss` reports TCP listeners and bound, unconnected UDP sockets from the current network namespace, including IPv4 and IPv6 addresses and ports. It does not report owners or connected UDP sockets. The same observations are available through `listening_sockets`; consumers must enforce their own authorization. The snapshot explicitly reports unavailable IPv6 tables when both are absent, as on kernels without IPv6. Other unavailable or oversized tables fail instead of presenting incomplete results as complete.

Diagnostic tables share tab-separated columns, `-` for unavailable optional values and replacement of terminal control characters with `?`. These display rules do not change the typed observations consumed by other interfaces.

The experimental read-only `ip link`, `addr`, `route` and `neigh` commands print numeric Linux family, interface, table and state values. A dash denotes an omitted kernel attribute, including a default route destination. They do not change network state. A kernel-interrupted dump is discarded and retried up to twice with a fresh socket; repeated interruption, truncation, timeout and resource exhaustion fail rather than returning partial observations. Interface and link-layer addresses may be sensitive operational information.

`ping 192.0.2.1` sends one IPv4 echo probe to a numeric address, with a two-second deadline. A valid reply exits successfully; no reply exits with status 1 and a distinct message. Socket and other execution errors also exit with status 1 and report diagnostic unavailability. Linux must permit the caller to create an ICMP datagram socket; permission failures are not reported as a lack of response. The probe has not yet been qualified on physical hardware.

`nslookup example.com` asks the local DNS service at the current LAN address for A and AAAA records. It requires a current controller observation; if that observation is unavailable, provide an explicit numeric IPv4 server as `nslookup example.com 192.0.2.1`. Each query has a three-second deadline and retries a truncated UDP reply over TCP. DNS errors, timeout and transport failures are reported separately; names received from a server are sanitized for the terminal. ARM64 BPI-R3 emulation has verified explicit queries against the local service and an independent virtual upstream. Physical-board and Web workflow qualification remain open.
