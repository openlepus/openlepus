import assert from "node:assert/strict";
import { servicesProfile } from "./router-lab.mjs";

export function clientLease(network) {
  assert.equal(network.leases.length, 1);
  const [lease] = network.leases;
  assert.equal(lease.mac, "52:54:00:00:02:02");
  assert.equal(lease.name, "openlepus-client");
  assert(BigInt(lease.expires) > BigInt(network.evidence.wired_dhcp_epoch));
  return lease.address;
}

// PID evidence comes from the isolated verification guest only.
export async function dnsCommand(router, name, sample) {
  router.send(name);
  await router.expect(new RegExp("^init: " + name + "$"));
  if (name === "dns-status") {
    const [, lan, radio, proxy, ap, station] = await router.expect(
      /^owner: pids lan-dns=(\d+) radio-dns=(\d+) proxy=(\d+) ap=(\d+) station=(\d+)$/,
    );
    return {lan, radio, proxy, ap, station};
  }
  if (name === "dhcp-status") {
    const [, lan, radio] = await router.expect(/^owner: pids lan-dhcp=(\d+) radio-dhcp=(\d+)$/);
    const [, dns, dhcp, at] = await router.expect(
      /^owner: lan-pss-kib dns=(\d+|unknown) dhcp=(\d+|shared|unknown) at=(\d+)$/,
    );
    if (sample) {
      const shared = servicesProfile === "combined";
      assert(Number(dns) > 0 && (shared ? dhcp === "shared" : Number(dhcp) > 0));
      const total = Number(dns) + (shared ? 0 : Number(dhcp));
      sample.diagnostic(servicesProfile + " LAN provider PSS at first verified lease and DNS readiness" +
        " (uptime " + at + " s, KiB) DNS=" + dns + " DHCP=" + dhcp + " total=" + total);
    }
    return {lan, radio};
  }
  await router.expect(new RegExp("^owner: " + name + "$"));
}
