# Linux service management

## Current images

The wired router and installed virtual device package six services in one multi-call executable. Each hard link starts a separate process. [PID 1](../apps/init/) runs separately and supervises `manager` and `network`. The network controller supervises `httpd`, `dhcpd`, `dnsd` and the `ntpd` observer.

[Dispatch](../services/linux/roles/) selects the role by executable name. The image, executable identity, parent, privileges and ownership determine whether a role can run. The device uses OpenLepus DHCP and DNS without a fallback.

A manager restart leaves forwarding, leases and network trial deadlines under their existing owners. Check service availability with an independent client and verify the process tree separately.

## Experiments

The [layout lab](../tests/service-layouts/) compares alternative supervisors and executable maps. Plan D gives PID 1 direct ownership of synthetic DHCP and DNS roles. The comparison lab uses dnsmasq as a reference. Neither configuration describes production supervision.
