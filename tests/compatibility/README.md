# Client interoperability

Run these tests explicitly after [building the guests](../../docs/testing.md#build-the-guests) and the [NTP fixture](../../docs/testing.md#ntp-correction). Use the same SDK, QEMU and build directory.

```sh
moon -C tests/compatibility test clients --deny-warn
```

To run one case, append `--filter '*udhcpc*'` or `--filter '*ntpd*'`.
The ARM64 system workflow also offers a `compatibility` input for a full manual run.

Each test checks the [pinned Alpine package](client.sha256) against its SHA-256 digest before extracting BusyBox into a temporary directory. Only the disposable client or observer image receives the binary.

- The DHCP client obtains a lease over a private QEMU link and validates its address, subnet, default gateway, resolver and lease lifetime.
- The NTP observer uses watch mode to check for stratum-3 replies after positive and negative clock corrections. Only the service under test adjusts the guest clock.
