import assert from "node:assert/strict";
import { servicesProfile } from "./router-lab.mjs";

export async function expectPost(page, path, body, expected, error) {
  const [status, code] = await page.evaluate(async ({path, body}) => {
    const response = await fetch("/api/v1/" + path, {
      method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify(body),
      signal:AbortSignal.timeout(10000),
    });
    await response.arrayBuffer();
    return [response.status, response.headers.get("X-OpenLepus-Code")];
  }, {path, body});
  assert.equal(status, expected, path);
  if (error) assert.equal(code, error);
}

// A 202 acknowledges admission. The controller and live dashboard
// independently report when the candidate is active.
export async function startWiredTrial(page, router, settings) {
  await expectPost(page, "config", settings, 202);
  await router.expect(/^settings pending$/);
  await page.locator("#confirm:enabled").waitFor();
}

export async function confirmWiredTrial(page, router) {
  const [response] = await Promise.all([
    page.waitForResponse(r => r.url().endsWith("/api/v1/confirm")),
    page.locator("#confirm:enabled").click(),
  ]);
  assert.equal(response.status(), 202);
  assert.equal(response.headers()["x-openlepus-code"], "saving");
  await router.expect(/^settings committed$/);
  await page.locator("#apply:enabled").waitFor({state:"attached"});
}

// Match the real LAN peer and require an unexpired, readable lease.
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
