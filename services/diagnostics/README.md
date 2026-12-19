# Linux maintenance commands

The shared service executable accepts `help`, `version`, `status`, `uptime`, `free`, `ps`, `dmesg` and `df`. Invoke a command with `/sbin/lepus <command>`. The development version identifies the services module version and does not identify a release artifact.

These read-only commands run without the manager. Status and memory reuse the dashboard metric definitions. Memory values are bytes, process RSS is KiB and uptime uses whole boot-time seconds. Missing process RSS and unavailable roles appear as a dash. Processes that disappear during collection are skipped. The process list reports known roles only for the canonical service executable and excludes full command lines.

The kernel log read preserves the ring and returns at most the latest 256 KiB. Kernel permissions may deny it. The filesystem report defaults to the root mount. Use `lepus df /absolute/path` to inspect a persistent mount or another filesystem. Free bytes and bytes available to unprivileged users are reported separately. Failed readings exit with status 1. Unknown commands or extra arguments retain the service dispatcher's rejection.

The commands share a library entry for the planned maintenance shell. Partial WAN callback markers remain subject to service admission and cannot enter diagnostic dispatch. The independent UART checks compare the reported service PIDs and parents with BusyBox observations before and after manager replacement.

This package is Linux-only. Record host execution, ARM64 emulation and board qualification separately.
