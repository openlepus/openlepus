# E2E fixtures and test profiles

Use the [test guide](testing.md#run-a-ci-test-group-locally) to select a
suite and build its inputs. A test owns its temporary files, deadline and
cleanup. Keep the network on loopback or private QEMU links.

## Where a check belongs

| Package | Responsibility |
| --- | --- |
| [Host tools](../tests/e2e/host/) | Build commands, archive validation and diagnostic reports. The [image audit](../tests/e2e/host/audit/main.mbt) exits with 0 for a clean image, 1 for findings and 2 for invalid input. |
| [Lab](../tests/e2e/host/lab/) | QEMU processes, disposable disks, serial queues, certificates and browser control. |
| [Network](../tests/e2e/host/network/) | Independent Ethernet peers, DHCP exchanges, DNS records and wired router sessions. |
| [Services](../tests/e2e/host/services/) | Executable dispatch, package boundaries, isolated netlink changes and service lifecycle. |
| [Routing](../tests/e2e/host/routing/) | WAN changes, missing disks, port order, address assignment and management recovery. |
| [LAN](../tests/e2e/host/lan/) | Linux leases, DNS forwarding, reservations and wired startup. |
| [Rescue](../tests/e2e/host/rescue/) | Recovery firmware, read-only media inspection and lease recovery across the Linux handoff. |
| [Firmware](../tests/e2e/host/firmware/) | Installation, signed updates, reboot, fallback and maintenance. |
| [Browser](../tests/e2e/browser/) | User actions, subscriptions, page probes and visible state. |

For board-specific setup, follow the [BPI-R3](testing.md#run-bpi-r3-tests),
[Zephyr](../tests/zephyr/README.md) or [FreeBSD](../platform/freebsd/README.md)
guide. Run the [layout experiments](../tests/service-layouts/) and
[benchmarks](../tests/service-bench/) with the [experiment launcher](../tools/service-experiments.mbtx).

## Browser and guest coordination

The [supervisor](../tools/browser.mbtx) starts the Manager or the
[Rescue HTTP fixture](../tests/e2e/rescue-fixture/main.mbt) and keeps
the Manager port stable across restarts. The [guest fixture](../tests/e2e/host/lab/browser.mbt)
runs Playwright while the host owns the VM. Both use a private loopback
channel with a fresh token. The [browser helper](../tests/e2e/browser/runner.mbt)
sends commands outside the page. Requests run in order so two actions
cannot consume the same serial output.

Check device behavior with an independent peer before asserting the Web
view. For example, the [Ethernet peer](../tests/e2e/host/routing/peer_test.mbt)
checks DHCP options, ARP and DNS. The [page probe](../tests/e2e/browser/routing/probe/feed.mbt)
observes the dashboard subscription through reloads and service restarts.

## Firmware

MoonBit includes profile-guarded cases in its total. A case outside the
active profile reports why its body was skipped. Use the
[installed job](../.github/ci/installed.sh) and
[guest workflow](../.github/workflows/guest.yml) for the full matrix.

- Set `OPENLEPUS_UPDATE=1` for signed updates and `OPENLEPUS_RECOVERY=1`
  for reset, one-shot Rescue and loader-specific recovery.
- For browser installation use `OPENLEPUS_BROWSER_INSTALL=1` with the
  media-test Direct EFI executable and the matching padded payload.
- Use `OPENLEPUS_LAB_REFERENCE=1` and the separate reference images with
  the `lab-reference` group for isolation, routing and reset.

## BPI-R3 serial capture

The [board fixture](../tests/e2e/host/bpi_r3/board_test.mbt) boots disposable card copies with the shared Lab. It drains UART and emulator diagnostics independently. Readiness checks distinguish boot ROM messages on stderr from guest output on stdout. Failure reports summarize progress and missing markers without dumping the console or card credentials. See [direct test commands](testing.md#run-bpi-r3-tests).

Set `OPENLEPUS_BPI_R3_LOG_DIR` to an existing, private absolute directory for per-boot logs. The runner keeps the last 131072 characters from each stream, including consumed prompts, and writes each file with mode 0600. The two files share a random suffix. Keep them out of CI artifacts and version control.

The [LAN peer](../tests/e2e/host/bpi_r3/link_test.mbt) exercises DHCP, ARP and DNS over QEMU streams. The [Playwright scenarios](../tests/e2e/browser/routing/board.mbt) use the existing authenticated lab channel to coordinate reboots. The board fixture owns the disk, QEMU, certificate checks and watchdog observations throughout.
