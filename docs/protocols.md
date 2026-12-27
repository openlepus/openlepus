# DHCPv4 and DNS reference cases

Use independent clients to check the [portable protocols](architecture.md#sans-io-networking) through real adapters. The wired image runs OpenLepus DHCP and DNS. Keep dnsmasq in the isolated comparison lab.

| Behavior | Evidence |
| --- | --- |
| Lease selection, conflict handling, renewal and expiry | [DHCP rules and packet cases](../libs/model/service/dhcp/) |
| Lease and address ownership after restart | [Independent LAN clients](../tests/e2e/host/lan/lease_recovery_test.mbt) |
| Local answers, forwarding, cache expiry and TCP framing | [DNS cases](../libs/model/service/dns/) and [forwarder tests](../tests/e2e/host/lan/dns_forwarder_test.mbt) |
| WAN renewal and withdrawal | [DHCP client tests](../tests/e2e/host/lan/dhcpclient_test.mbt) |
| Volatile recovery leases and local answers | [Firmware clients](../tests/e2e/host/rescue/) |
| Worker isolation and DNS saturation | [Provider recovery](testing.md#service-isolation) and [forwarder checks](../tests/e2e/host/lan/dns_forwarder_test.mbt) |

Keep checks for malformed input, exhausted capacity, late replies and deadlines alongside each owner. Verify actual replies, refusals and recovery on the wire.
