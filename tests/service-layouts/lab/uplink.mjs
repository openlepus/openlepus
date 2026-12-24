import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { clientLease, dnsCommand } from "./controller.mjs";
import { loopbackPort } from "./loopback.mjs";
import {
  admin, boot, networkOnReload, secondAdmin, servicesProfile, subscriptionOnReload, wiredServices,
} from "./router-lab.mjs";

const lanLease = /^lease=10\.42\.0\.1(?:[0-4]\d|50) mask=255\.255\.255\.0 gateway=10\.42\.0\.1 dns=10\.42\.0\.1$/;
const first = /^probe source=192\.0\.2\.40 destination=203\.0\.113\.80$/;
const second = /^probe source=198\.51\.100\.60 destination=203\.0\.113\.81$/;

export async function renewLan(client, {checkDns = false} = {}) {
  client.send("renew-lan");
  await client.expect(/^init: renew-lan$/);
  const [lease] = await client.expect(lanLease);
  if (checkDns) {
    const [, result] = await client.expect(/^dns tcp wired (ready|failed)$/);
    assert.equal(result, "ready");
  }
  // A lease is printed by udhcpc before its parent can retire the old relay.
  // Keep the same tabs, but wait for a listener on the current address.
  const [listener] = await client.expect(/^relay (?:ready|retained)$/);
  return lease + " / " + listener;
}

export async function wanLease(t, {layout, cpus, observeOwner, onLine} = {}) {
  const dir = await mkdtemp("/tmp/openlepus-uplink-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const wired = layout ? {wan:"eth1", lan:"eth0", layout} : undefined;
  const identity = wired ? "wired" : "admin";
  const dual = ["dns", "native"].includes(servicesProfile);
  const router = boot(t, dir, "router", [["wan","01:01"],["lan","02:01"]], undefined, {radios:0, wired, cpus, onLine, linkControl:!layout});
  await router.expect(/routing ready/);
  const upstream = boot(t, dir, "upstream", [["wan","01:02"]], undefined, {uplink:true});
  const port = await loopbackPort();
  const client = boot(t, dir, "client", [["lan","02:02"]], port, {uplink:true, dnsProbe:dual});
  await upstream.expect(/^uplink ready 192\.0\.2\.1$/);
  await client.expect(lanLease);
  await client.expect(/^relay ready$/);
  const page = await admin(t, port, {services:wiredServices, identity});
  const en = await secondAdmin(page);
  const original = (await networkOnReload(en)).settings;
  assert.equal(original.wan_mode, "Static");
  const leased = {...original, wan_mode:"Dhcp"};
  const dhcp = page.locator("#set-dhcp");

  async function linuxWan(cidr, gateway, resolver) {
    const expected = cidr ? ["inet " + cidr, "default via " + gateway] : [];
    if (resolver) expected.push("server=" + resolver);
    if (dual && resolver) {
      expected.push("server=203.0.113." + (resolver.endsWith(".53") ? "55" : "56"));
    }
    router.send("wan-status");
    await router.expect(/^init: wan-status$/);
    const observed = [];
    for (;;) {
      const [, line] = await router.expect(/^owner: wan (.*)$/);
      if (line.startsWith("clients=")) {
        assert.equal(line, "clients=0", "the native WAN client has no BusyBox child");
        break;
      }
      if (line.startsWith("server=")) {
        assert.match(line, /@eth[01]$/);
        observed.push(line.split("@")[0]);
      } else {
        observed.push(line.split(" ").slice(0, line.startsWith("inet ") ? 2 : 3).join(" "));
      }
    }
    assert.deepEqual(observed, expected);
  }

  async function checkDns(stream, online, previous = 0n) {
    if (!dual) return 0n;
    // A local answer must remain available while the WAN has no resolver.
    // Once online, only the second address in option 6 can answer.
    const matches = sample => sample?.readiness === "Ready" &&
      sample.has_resolver === online && (online ? BigInt(sample.alternate_successes) > previous :
        sample.upstream === undefined && sample.upstream_at === undefined);
    const report = payload => JSON.parse(payload).data?.["network.status"]?.dns?.wired;
    let sample = stream.data["network.status"].dns?.wired;
    if (!matches(sample)) {
      const frame = await stream.feed.waitForFrame({
        predicate: ({payload}) => matches(report(payload)),
      });
      sample = report(frame.payload);
    }
    const successes = BigInt(sample.alternate_successes);
    assert(BigInt(sample.alternate_attempts) >= successes);
    assert(BigInt(sample.forwarded) >= successes);
    assert(!JSON.stringify(sample).includes("transfer.example.com"));
    for (const [view, label, offline] of [
      [page, "本地服务就绪", "无上游服务器"],
      [en, "Local service ready", "No upstream server"],
    ]) {
      await view.waitForFunction(({label, offline, online, successes}) =>
        document.getElementById("dns-wired-local")?.textContent === label &&
        (online ?
          Number(document.getElementById("dns-wired-alternate-successes")?.textContent) >= successes :
          document.getElementById("dns-wired-upstream")?.textContent === offline),
        {label, offline, online, successes:Number(successes)});
    }
    t.diagnostic("Local DNS ready, resolver=" + online + ", successful alternate replies=" + successes);
    return successes;
  }

  async function selectMode(enabled) {
    if (!await dhcp.isVisible()) await page.locator("#wired-toggle").click();
    await dhcp.setChecked(enabled);
    const response = page.waitForResponse(r => r.url().endsWith("/config"));
    await page.locator("#apply").click();
    assert.equal((await response).status(), 202);
    await router.expect(/^settings pending$/);
    await page.locator("#confirm:enabled").click();
    await router.expect(/^settings committed$/);
    await page.locator("#apply:enabled").waitFor({state:"attached"});
  }

  async function active(zh, english, cidr, gateway, resolver, timeout = 30000) {
    for (const [view, source] of [[page, zh], [en, english]]) {
      await view.waitForFunction(values =>
        document.querySelector('#status[data-state="fresh"]') !== null &&
        ["wan-source","wan-ip","gateway-target","wan-resolver"].every((id, i) =>
          document.getElementById(id).textContent === values[i]),
        [source, cidr, gateway, resolver], {timeout});
      assert(await view.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    }
    t.diagnostic([english, cidr, gateway, resolver].join(" "));
  }

  await active("静态", "Static", "192.0.2.2/24", "192.0.2.1", "192.0.2.1");
  await client.live(/^probe source=192\.0\.2\.2 destination=203\.0\.113\.80$/);
  await selectMode(true);
  await active("DHCP · 已获取", "DHCP · Bound", "192.0.2.40/24", "192.0.2.1", "203.0.113.53");
  let {feed, data} = await subscriptionOnReload(en);
  const bound = data["network.status"];
  assert.deepEqual(bound.settings, leased);
  assert.equal(bound.wan.address, "192.0.2.40/24");
  let initial = bound.uplink.expires_at;
  assert.match(initial, /^\d+$/);
  const services = await dnsCommand(router, "dns-status");
  assert.notEqual(services.lan, "0");
  await linuxWan("192.0.2.40/24", "192.0.2.1", "203.0.113.53");
  await client.live(first);
  await checkDns({feed, data}, true);

  if (!layout) {
    // QEMU changes the virtual NIC's physical carrier; the guest reports the
    // kernel observation independently of the monitor's command response.
    await router.setLink("wan", false);
    router.send("wan-carrier");
    await router.expect(/^init: wan-carrier$/);
    await router.expect(/^owner: wan carrier=0$/);
    await client.live(/^probe failed$/);
    await active("DHCP · 已失效", "DHCP · Expired", "—", "—", "—", 10000);
    await linuxWan();
    const disconnected = await networkOnReload(page);
    assert.deepEqual(disconnected.uplink, {state:"Expired"});
    assert.equal(disconnected.wan.address, "");
    assert.equal(disconnected.evidence.gateway_ping, undefined);
    assert.equal(disconnected.controller, "Current", "LAN management remains live without carrier");
    assert.deepEqual(disconnected.settings, leased);
    assert(await page.locator("#apply").isEnabled(), "LAN management remains available without carrier");
    await router.setLink("wan", true);
    router.send("wan-carrier");
    await router.expect(/^init: wan-carrier$/);
    await router.expect(/^owner: wan carrier=1$/);
    await active("DHCP · 已获取", "DHCP · Bound", "192.0.2.40/24", "192.0.2.1", "203.0.113.53");
    await linuxWan("192.0.2.40/24", "192.0.2.1", "203.0.113.53");
    await client.live(first);
    // Reacquisition alone must never satisfy the renewal assertion.
    ({feed, data} = await subscriptionOnReload(en));
    initial = data["network.status"].uplink.expires_at;
    assert.match(initial, /^\d+$/);
    t.diagnostic("WAN carrier down/up observed; LAN management and forwarding recovered");
  }

  // A later ACK must extend the deadline while the same lease is in use.
  const {payload} = await feed.waitForFrame({
    timeout:80000,
    predicate({payload}) {
      const link = JSON.parse(payload).data?.["network.status"]?.uplink;
      return link?.state === "Bound" && BigInt(link.expires_at) > BigInt(initial);
    },
  });
  const renewed = JSON.parse(payload).data["network.status"].uplink;
  assert.deepEqual(renewed, {...bound.uplink, expires_at:renewed.expires_at});
  t.diagnostic("WAN renewal extended expiry from " + initial + " to " + renewed.expires_at + " s");
  upstream.send("uplink-off");
  await upstream.expect(/^uplink offline$/);
  await client.live(/^probe failed$/);
  await active("DHCP · 已失效", "DHCP · Expired", "—", "—", "—", 165000);
  await router.expect(/^WAN DHCP rebinding$/);
  const outage = await subscriptionOnReload(en);
  const expired = outage.data["network.status"];
  assert.deepEqual(expired.uplink, {state:"Expired"});
  assert.equal(expired.wan.address, "");
  assert.equal(expired.evidence.gateway_ping, undefined);
  assert.equal(expired.controller, "Current");
  assert(await page.locator("#apply").isEnabled());
  await linuxWan();
  const before = await checkDns(outage, false);
  t.diagnostic(await renewLan(client, {checkDns:dual}));
  const recovery = await subscriptionOnReload(en);
  assert.deepEqual(recovery.data["network.status"].settings, leased);
  assert.deepEqual(await dnsCommand(router, "dns-status"), services);

  upstream.send("uplink-next");
  await upstream.expect(/^uplink ready 198\.51\.100\.1$/);
  await active("DHCP · 已获取", "DHCP · Bound", "198.51.100.60/25", "198.51.100.1", "203.0.113.54");
  await client.live(second);
  await checkDns(recovery, true, before);
  await linuxWan("198.51.100.60/25", "198.51.100.1", "203.0.113.54");
  assert.deepEqual(await dnsCommand(router, "dns-status"), services);

  // No finally block runs in the dead owner. Its socket descriptors close
  // with the process; its successor starts a fresh in-process client session.
  const checkReplacement = await observeOwner?.(router);
  router.send("kill-owner");
  const [, owner] = await router.expect(/^init: kill-owner pid=(\d+)$/);
  if (layout) await router.expect(new RegExp("^MC1 reaped role=network pid=" + owner + "$"));
  await router.expect(/^routing ready /);
  await checkReplacement?.(Number(owner));
  await client.live(second);
  await linuxWan("198.51.100.60/25", "198.51.100.1", "203.0.113.54");

  // Boot the saved mode without a server. Neither the lease nor the static
  // fallback values may appear as active settings before the first ACK.
  upstream.send("uplink-off");
  await upstream.expect(/^uplink offline$/);
  router.send("reboot");
  await router.expect(/init: ready pid=1/, 240000);
  await router.expect(/routing ready/);
  // The relay can still use its pre-reboot address while the client is
  // discovering a new lease. Finish that handoff before opening more TLS
  // connections through it. Keep both existing dashboards connected.
  t.diagnostic("After reboot " + await renewLan(client));
  await active("DHCP · 等待中", "DHCP · Waiting", "—", "—", "—", 60000);
  const waiting = await networkOnReload(en);
  assert.deepEqual(waiting.settings, leased);
  assert.deepEqual(waiting.uplink, {state:"Waiting"});
  await linuxWan();
  upstream.send("uplink-first");
  await upstream.expect(/^uplink ready 192\.0\.2\.1$/);
  await client.live(first);
  {
    // Keep the server identifier fixed. A different server's NAK can be
    // ignored until lease expiry, which would bypass NAK handling entirely.
    const live = await subscriptionOnReload(en);
    assert.equal(live.data["network.status"].wan.address, "192.0.2.40/24");
    upstream.send("uplink-reject");
    await upstream.expect(/^uplink ready 192\.0\.2\.1$/);
    const [[nak], [received], invalidated] = await Promise.all([
      upstream.expect(/DHCPNAK\(eth0\) 192\.0\.2\.40 /, 90000),
      router.expect(/^WAN DHCP NAK$/, 90000),
      live.feed.waitForFrame({
        timeout:90000,
        predicate: ({payload}) => JSON.parse(payload).data?.["network.status"]?.uplink?.state === "Expired",
      }),
    ]);
    t.diagnostic(nak + " / " + received);
    assert.equal(JSON.parse(invalidated.payload).data["network.status"].wan.address, "");
    await active("DHCP · 已获取", "DHCP · Bound", "192.0.2.50/24", "192.0.2.1", "203.0.113.53");
    await linuxWan("192.0.2.50/24", "192.0.2.1", "203.0.113.53");
    await client.live(/^probe source=192\.0\.2\.50 destination=203\.0\.113\.80$/);
  }
  await selectMode(false);
  await active("静态", "Static", "192.0.2.2/24", "192.0.2.1", "192.0.2.1");
  await linuxWan("192.0.2.2/24", "192.0.2.1");
  await client.live(/^probe source=192\.0\.2\.2 destination=203\.0\.113\.80$/);
  // Reload the same observer through the current relay after confirmation.
  const restored = await networkOnReload(en);
  assert.equal(restored.controller, "Current");
  assert.equal(restored.deadline, 0);
  assert.equal(restored.trial_id, undefined);
  assert.equal(restored.uplink.state, "Static");
  assert.deepEqual(restored.settings, original);
  if (servicesProfile !== "combined") {
    // Prove the replacement can grant a lease without restarting DNS.
    const address = clientLease(restored);
    const dns = await dnsCommand(router, "dns-status");
    const originalDhcp = await dnsCommand(router, "dhcp-status");
    await dnsCommand(router, "stop-lan-dhcp");
    await client.live(/^probe source=192\.0\.2\.2 destination=203\.0\.113\.80$/);
    assert((await renewLan(client)).startsWith("lease=" + address + " "));
    const dhcp = await dnsCommand(router, "dhcp-status");
    assert(Number(dhcp.lan) > 1 && dhcp.lan !== originalDhcp.lan);
    assert.deepEqual(await dnsCommand(router, "dns-status"), dns);
    // Force another exchange while the DNS worker cannot respond.
    await dnsCommand(router, "pause-lan-dns");
    assert((await renewLan(client)).startsWith("lease=" + address + " "));
    assert.deepEqual(await dnsCommand(router, "dhcp-status"), dhcp);
    await dnsCommand(router, "resume-lan-dns");
    await client.live(/^probe source=192\.0\.2\.2 destination=203\.0\.113\.80$/);
    assert.equal(clientLease(await networkOnReload(en)), address);
    t.diagnostic("LAN peer reacquired the same address after DHCP replacement and with DNS paused");
  }
}
