import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { chmod, copyFile, mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { setTimeout as delay } from "node:timers/promises";
import test from "node:test";
import { buildPath } from "./artifacts.mjs";
import { ACK, REQUEST, client, openDhcp, shareLan } from "./dhcp-client.mjs";
import { leaseLookups } from "./dns-wire.mjs";
import { loopbackPort } from "./loopback.mjs";
import { admin, boot, networkOnReload, wiredServices } from "./router-lab.mjs";
import { checkDeviceIdentity } from "./setup-card.mjs";

test("requested LAN restarts preserve independent DNS and DHCP clients", {timeout:165000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-restart-lan-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const image = await readFile(buildPath("device/boot.cpio"));
  const card = checkDeviceIdentity("device", image);
  // Instrument a disposable archive only. The wrapper starts an independent
  // /proc observer and restores the real PID 1 before executing it.
  const init = execFileSync("cpio", ["-i", "--quiet", "--to-stdout", "init"], {input:image});
  assert(init.length > 0, "missing original init");
  await writeFile(dir + "/init.real", init, {mode:0o755});
  execFileSync("clang", ["--target=aarch64-linux-musl", "-fuse-ld=lld", "-Os", "-fno-builtin",
    "-fno-stack-protector", "-nostdlib", "-static", "-Wl,-e,_start",
    "tests/e2e/restart-census.c", "-o", dir + "/init"]);
  // The production image has no maintenance command. Supply its separately
  // built multi-call ELF only to this test archive to exercise the real CLI.
  await mkdir(dir + "/sbin");
  await copyFile(buildPath("aarch64/lepus-maintenance"), dir + "/sbin/service");
  // The unprivileged probe must reach the CLI even with a private build umask.
  await chmod(dir + "/sbin/service", 0o755);
  const overlay = execFileSync("cpio", ["-o", "-H", "newc", "--owner=0:0", "--quiet"],
    {cwd:dir, input:"init.real\ninit\nsbin/service\n", maxBuffer:16*1024*1024});
  const testInitrd = dir + "/observed.cpio";
  await writeFile(testInitrd, Buffer.concat([image, overlay]));
  const aux = [], observations = [], cli = [], locks = [], starts = [], exits = [], owners = [], killed = [];
  const wired = {wan:"eth1", lan:"eth0", embedded:true, testInitrd};
  const router = boot(t, dir, "router", [["wan","11:01"],["switch","12:01"]], undefined, {
    wired, onLine(line) {
      const start = /^init: started pid=(\d+)$/.exec(line);
      if (start) starts.push(start[1]);
      const reap = /^init: reaped pid=(\d+) status=/.exec(line);
      if (reap) exits.push(reap[1]);
      if (reap && line.endsWith("status=137")) killed.push(reap[1]);
      if (/^init: owner pid=/.test(line)) owners.push(line);
      const worker = /^RESTART-AUX https=(\d+) ntp=(\d+)$/.exec(line);
      if (worker) aux.push({https:Number(worker[1]),ntp:Number(worker[2])});
      const match = /^RESTART-CENSUS dns=(\d+) dhcp=(\d+)$/.exec(line);
      if (match) observations.push({dns:Number(match[1]), dhcp:Number(match[2])});
      if (/^RESTART-(CLI (PASS|FAIL|BUSY)|UNPRIV DENIED)$/.test(line)) cli.push(line);
      if (line === "Restart lan-dnsd: busy") cli.push("RESTART-CLI DETAIL BUSY");
      if (/^RESTART-LOCK (HELD|RELEASED|FAIL)$/.test(line)) locks.push(line);
    },
  });
  await router.expect(/^routing ready wan=eth1 lan=eth0$/);
  async function census(predicate) {
    const end = performance.now() + 10000;
    while (performance.now() < end) {
      const found = observations.find(predicate);
      if (found) return found;
      await delay(100);
    }
    assert.fail("no matching live process census: " + JSON.stringify(observations));
  }
  const initial = await census(() => true);
  const peer = client(10);
  await shareLan(router, dir, peer.mac);
  const port = await loopbackPort();
  const relay = boot(t, dir, "client", [["lan","02:02"]], port);
  await relay.expect(/^relay ready$/);
  const scope = {
    mac:Buffer.from("525400001201", "hex"), server:Buffer.from([10,42,0,1]),
    mask:Buffer.from([255,255,255,0]), first:Buffer.from([10,42,0,100]),
    last:Buffer.from([10,42,0,150]), router:Buffer.from([10,42,0,1]),
    dns:Buffer.from([10,42,0,1]), leaseSeconds:3600, durable:true, reference:false,
  };
  const link = await openDhcp(t, dir + "/peer", scope);
  const {address} = await link.bind(peer, {hostname:"Desk"});
  await leaseLookups(link, peer, address).expect("desk.lan.test", address);
  const page = await admin(t, port, {services:wiredServices, router, identity:"device", card});
  const prior = await page.evaluate(async () => (await fetch("/api/v1/service/restart")).json());
  router.send("l");
  const lockDeadline = performance.now() + 10000;
  while (!locks.length && performance.now() < lockDeadline) await delay(100);
  assert.deepEqual(locks, ["RESTART-LOCK HELD"]);
  const conflict = await page.evaluate(async previous => {
    const response = await fetch("/api/v1/service/restart", {
      method:"POST", headers:{"Content-Type":"application/json"},
      body:JSON.stringify({owner:previous.owner, target:"lan-dnsd", epoch:previous["lan-dnsd"]}),
    });
    return response.status;
  }, prior);
  assert.equal(conflict, 409);
  router.send("b");
  const busyDeadline = performance.now() + 10000;
  while (cli.length < 2 && performance.now() < busyDeadline) await delay(100);
  assert.deepEqual(cli, ["RESTART-CLI DETAIL BUSY", "RESTART-CLI BUSY"]);
  cli.length = 0;
  const afterBusy = await page.evaluate(async () => (await fetch("/api/v1/service/restart")).json());
  assert.deepEqual(afterBusy, prior);
  router.send("x");
  const releaseDeadline = performance.now() + 10000;
  while (locks.length < 2 && performance.now() < releaseDeadline) await delay(100);
  assert.deepEqual(locks, ["RESTART-LOCK HELD", "RESTART-LOCK RELEASED"]);
  await page.locator("#diagnostics").evaluate(element => { element.open = true; });
  await page.locator("#service-restart-refresh").click();
  await page.locator("#service-restart-dns:enabled").click();
  await page.locator("#service-restart-confirm:enabled").click();
  await page.locator("#service-restart-feedback").filter({hasText:"服务已重启"}).waitFor();
  const dns = await census(row => row.dns !== initial.dns);
  assert.equal(dns.dhcp, initial.dhcp, "DHCP process changed during DNS restart");
  await leaseLookups(link, peer, address).expect("desk.lan.test", address);
  await page.locator("#service-restart-refresh").click();
  await page.locator("#service-restart-dhcp:enabled").click();
  await page.locator("#service-restart-confirm:enabled").click();
  await page.locator("#service-restart-feedback").filter({hasText:"服务已重启"}).waitFor();
  const dhcp = await census(row => row.dhcp !== initial.dhcp);
  assert.equal(dhcp.dns, dns.dns, "DNS process changed during DHCP restart");
  t.diagnostic(`live DNS PID ${initial.dns} -> ${dns.dns}; DHCP PID ${initial.dhcp} -> ${dhcp.dhcp}`);
  const renewal = link.send(peer, REQUEST, {ciaddr:address, unicast:true});
  assert.deepEqual(await link.reply(renewal, ACK), address);
  await leaseLookups(link, peer, address).expect("desk.lan.test", address);
  router.send("r");
  const deadline = performance.now() + 10000;
  while (!cli.length && performance.now() < deadline) await delay(100);
  assert.deepEqual(cli, ["RESTART-CLI PASS"]);
  const cliDns = await census(row => row.dns !== initial.dns && row.dns !== dns.dns);
  assert.equal(cliDns.dhcp, dhcp.dhcp, "DHCP process changed during CLI restart");
  await leaseLookups(link, peer, address).expect("desk.lan.test", address);
  t.diagnostic(`CLI DNS PID ${dns.dns} -> ${cliDns.dns}; DHCP PID ${cliDns.dhcp} unchanged`);
  const beforeDenied = await page.evaluate(async () => (await fetch("/api/v1/service/restart")).json());
  const checkpoint = observations.length;
  router.send("u");
  const deniedDeadline = performance.now() + 10000;
  while (cli.length < 2 && performance.now() < deniedDeadline) await delay(100);
  assert.deepEqual(cli, ["RESTART-CLI PASS", "RESTART-UNPRIV DENIED"]);
  // Allow the independent observer to report any unexpected replacement.
  await delay(500);
  const afterDenied = await page.evaluate(async () => (await fetch("/api/v1/service/restart")).json());
  assert.deepEqual(afterDenied, beforeDenied, "unprivileged command changed owner state");
  assert(observations.slice(checkpoint).every(row => row.dns === cliDns.dns && row.dhcp === cliDns.dhcp));
  await leaseLookups(link, peer, address).expect("desk.lan.test", address);

  // Manager recovery must survive losing its own response. Check PID 1's
  // result and the old process exit, then verify independent wired clients.
  const review = () => page.evaluate(async () => {
    const res = await fetch("/api/v1/service/manager", {cache:"no-store"});
    if (!res.ok) throw Error("manager review unavailable " + res.status);
    return res.json();
  });
  const old = await review();
  assert.equal(starts.length, 1);
  await page.locator("#service-restart-refresh").click();
  await page.locator("#service-restart-manager:enabled").click();
  await page.locator("#service-restart-confirm:enabled").click();
  await page.locator("#service-restart-feedback").filter({hasText:"服务已重启"}).waitFor({timeout:20000});
  await page.locator("#status[data-state=fresh]").waitFor();
  assert.equal(starts.length, 2);
  assert(exits.includes(starts[0]));
  const current = await review();
  assert.equal(current.owner, old.owner);
  assert.notEqual(current.epoch, old.epoch);
  assert.equal(await page.evaluate(async intent => (await fetch("/api/v1/service/manager", {
    method:"POST", headers:{"Content-Type":"application/json"},body:JSON.stringify(intent),
  })).status, old), 409);
  await leaseLookups(link, peer, address).expect("desk.lan.test", address);
  cli.length = 0;
  router.send("m");
  const until = performance.now() + 18000;
  while (!cli.length && performance.now() < until) await delay(100);
  assert.deepEqual(cli, ["RESTART-CLI PASS"]);
  assert.equal(starts.length, 3);
  assert(killed.includes(starts[1]), "PID 1 must reap the unresponsive manager after escalation");
  assert.equal(owners.length, 1);
  const recovered = await networkOnReload(page);
  assert.equal(recovered.controller, "Current");
  const mac = peer.mac.toString("hex").match(/../g).join(":");
  assert.equal(recovered.leases.find(row => row.mac === mac)?.address, address.join("."));
  assert.deepEqual(await page.evaluate(async () => (await fetch("/api/v1/service/restart")).json()), afterDenied);
  await leaseLookups(link, peer, address).expect("desk.lan.test", address);

  await page.locator("#diagnostics").evaluate(element => { element.open = true; });
  assert.equal(aux.length, 1);
  for (const via of ["web","cli"]) for (const role of ["ntp","https"]) {
    const before = aux.at(-1), count = aux.length;
    const target = role === "https" ? "httpd" : "ntpd";
    const snapshot = await page.evaluate(async () => (await fetch("/api/v1/service/restart")).json());
    assert(snapshot[target]);
    if (via === "web") {
      await page.locator("#service-restart-refresh").click();
      await page.locator("#service-restart-" + role + ":enabled").click();
      await page.locator("#service-restart-confirm:enabled").click();
      await page.locator("#service-restart-feedback").filter({hasText:"服务已重启"}).waitFor({timeout:20000});
    } else {
      cli.length = 0;
      router.send(role === "https" ? "h" : "n");
      const limit = performance.now() + 15000;
      while (!cli.length && performance.now() < limit) await delay(100);
      assert.deepEqual(cli, ["RESTART-CLI PASS"]);
    }
    const limit = performance.now() + 5000;
    while (aux.length === count && performance.now() < limit) await delay(100);
    assert.equal(aux.length, count + 1);
    assert.notEqual(aux.at(-1)[role], before[role]);
    assert.deepEqual({...aux.at(-1),[role]:before[role]}, before);
    await page.locator("#status[data-state=fresh]").waitFor();
    const stale = {owner:snapshot.owner, target, epoch:snapshot[target]};
    if (role === "https") stale.operation = "stale-" + count;
    assert.equal(await page.evaluate(async intent => (await fetch("/api/v1/service/restart", {
      method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify(intent),
    })).status, stale), 409);
    assert.deepEqual(observations.at(-1), cliDns);
    assert.equal(starts.length, 3);
    assert.equal(owners.length, 1);
    await leaseLookups(link, peer, address).expect("desk.lan.test", address);
  }

  // The controller, not the manager, owns the trial and its expiry.
  if (!await page.locator("#set-last").isVisible()) await page.locator("#wired-toggle").click();
  await page.locator("#set-last").fill("10.42.0.160");
  await page.locator("#apply:enabled").click();
  await router.expect(/^settings pending$/);
  await page.locator("#confirm:enabled").waitFor();
  const trial = await networkOnReload(page);
  assert(trial.deadline > 0 && trial.trial_id);
  const controller = () => page.evaluate(async () => (await fetch("/api/v1/service/network")).json());
  const sendController = intent => page.evaluate(async value => (await fetch("/api/v1/service/network", {
    method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify(value),
  })).status, intent);
  const blocked = await controller();
  assert.equal(blocked.target, "network");
  assert.equal(await sendController(blocked), 409);
  assert.equal(owners.length, 1);
  cli.length = 0;
  router.send("m");
  const trialLimit = performance.now() + 18000;
  while (!cli.length && performance.now() < trialLimit) await delay(100);
  assert.deepEqual(cli, ["RESTART-CLI PASS"]);
  assert.equal(starts.length, 4);
  assert(killed.includes(starts[2]));
  const retained = await networkOnReload(page);
  assert.equal(retained.trial_id, trial.trial_id);
  assert.equal(retained.deadline, trial.deadline);
  await router.expect(/^settings restored$/, 65000);
  const restored = await networkOnReload(page);
  assert.equal(restored.deadline, 0);
  assert.equal(restored.settings.last, recovered.settings.last);
  assert.equal(restored.leases.find(row => row.mac === mac)?.address, address.join("."));
  assert.equal(owners.length, 1);
  await leaseLookups(link, peer, address).expect("desk.lan.test", address);
  for (const via of ["web","cli"]) {
    const old = await controller();
    const count = owners.length;
    const oldPid = owners.at(-1).split("=")[1];
    if (via === "web") {
      await page.locator("#diagnostics").evaluate(element => { element.open = true; });
      await page.locator("#service-restart-refresh").click();
      await page.locator("#service-restart-network:enabled").click();
      await page.locator("#service-restart-confirm:enabled").click();
      await page.locator("#service-restart-feedback").filter({hasText:"服务已重启"}).waitFor({timeout:20000});
    } else {
      cli.length = 0;
      router.send("c");
      const limit = performance.now() + 18000;
      while (!cli.length && performance.now() < limit) await delay(100);
      assert.deepEqual(cli, ["RESTART-CLI PASS"]);
    }
    assert.equal(owners.length, count + 1);
    assert(exits.includes(oldPid), "previous network controller must have exited");
    assert.equal(starts.length, 4, "manager survived controller replacement");
    await page.locator("#status[data-state=fresh]").waitFor();
    const current = await networkOnReload(page);
    assert.equal(current.controller, "Current");
    assert.equal(current.deadline, 0);
    assert.deepEqual(current.settings, restored.settings);
    assert.equal(current.leases.find(row => row.mac === mac)?.address, address.join("."));
    assert.notEqual((await controller()).epoch, old.epoch);
    assert.equal(await sendController(old), 409);
    const renew = link.send(peer, REQUEST, {ciaddr:address, unicast:true});
    assert.deepEqual(await link.reply(renew, ACK), address);
    await leaseLookups(link, peer, address).expect("desk.lan.test", address);
    t.diagnostic(via + " replaced controller " + oldPid + " with " + owners.at(-1));
  }
});
