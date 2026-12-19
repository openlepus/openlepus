import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, stat } from "node:fs/promises";
import { get } from "node:https";
import test from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { buildPath } from "./artifacts.mjs";
import { bootR3, checkHardwareLayout } from "./bpi-r3.mjs";
import { loopbackPort } from "./loopback.mjs";
import { checkDeviceIdentity } from "./setup-card.mjs";

async function systemStatus(port, card, ca) {
  return new Promise(resolve => {
    const request = get({
      hostname:"127.0.0.1", port, ca, path:"/api/v1/system",
      auth:card.username + ":" + card.password, agent:false,
      signal:AbortSignal.timeout(2000),
    }, response => {
      response.resume();
      resolve(response.statusCode);
    });
    request.once("error", () => resolve(0));
  });
}

async function expectWeb(port, card, ca) {
  for (let attempt = 0; attempt < 8; attempt++) {
    if ((await systemStatus(port, card, ca)) === 200) return;
    await delay(250);
  }
  assert.fail("Authenticated Web API did not recover");
}

// Check actual parentage independently of the init log and image manifest.
async function servicePids(router) {
  router.send("echo BEGIN; ps -o pid,ppid,args; echo END");
  const [, table] = await router.expect(/\nBEGIN\r?\n([\s\S]*?)\nEND\r?\n/, 10000);
  const roles = {};
  for (const [, pid, parent, role] of table.matchAll(/^\s*(\d+)\s+(\d+)\s+\/sbin\/lepus (\w+)\b/gm)) {
    assert(!roles[role], "duplicate " + role);
    roles[role] = {pid, parent};
  }
  assert.deepEqual(Object.keys(roles).sort(), ["dhcpd","dnsd","httpd","manager","network","ntpd"]);
  assert.equal(roles.manager.pid, router.manager());
  assert.equal(roles.manager.parent, "1");
  assert.equal(roles.network.parent, "1");
  for (const name of ["dhcpd","dnsd","httpd","ntpd"]) assert.equal(roles[name].parent, roles.network.pid);
  return roles;
}

async function wakeLogin(router) {
  // A respawn is logged before getty opens and configures the UART.
  const wake = setInterval(() => router.send(""), 500);
  try {
    router.send("");
    await router.expect(/login: /, 12000);
  } finally {
    clearInterval(wake);
  }
}

test("BPI-R3 UART requires its own password and can recover the Web manager", {timeout:210000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-r3-serial-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const identity = "device-hardware-rescue";
  const archive = await readFile(buildPath(identity, "boot.cpio"));
  checkHardwareLayout(archive);
  const card = checkDeviceIdentity(identity, archive);
  const passwordPath = buildPath(identity, "serial-password");
  const password = (await readFile(passwordPath, "utf8")).trim();
  assert.equal((await stat(passwordPath)).mode & 0o777, 0o600);
  assert(/^[0-9a-f]{48}$/.test(password));
  assert(password !== card.password && !archive.includes(password), "serial password must stay private and independent");
  const ca = await readFile(buildPath(identity, "server.crt"));
  const port = await loopbackPort();
  const router = await bootR3(t, dir, {port, serialRescue:true});

  await wakeLogin(router);
  router.send("root");
  await router.expect(/Password: /, 5000);
  router.send(card.password);
  await router.expect(/Login incorrect/, 10000);
  await router.expect(/login: /, 10000);
  router.send("root");
  await router.expect(/Password: /, 5000);
  router.send(password);
  await router.expect(/(?:^|\n)(?:\/|~) # /, 10000);
  router.send("busybox id -u; dmesg | busybox grep -m1 'Machine model'; ip link show dev lan0");
  await router.expect([/(?:^|\n)0\r?\n/, /Machine model: Bananapi BPI-R3/, /\d+: lan0(?:@[^:\r\n]+)?:/], 15000);

  await expectWeb(port, card, ca);
  const before = await servicePids(router);
  const pid = router.manager();
  assert(/^\d+$/.test(pid ?? "") && Number(pid) > 1);
  router.send("kill -STOP " + pid + " && printf 'manager paused\\n'");
  await router.expect(/(?:^|\n)manager paused\r?\n/, 5000);
  assert.notEqual(await systemStatus(port, card, ca), 200);
  router.expectExit(pid);
  router.send("kill -TERM " + pid + "; kill -CONT " + pid);
  await router.expect(new RegExp("init: reaped pid=" + pid + " status="), 10000);
  const replacement = await router.expect(/init: started pid=(\d+)/, 18000);
  assert.notEqual(replacement[1], pid);
  await expectWeb(port, card, ca);
  const after = await servicePids(router);
  assert.deepEqual(after, {...before, manager:{pid:replacement[1], parent:"1"}});

  router.send("exit");
  await router.expect(/init: serial rescue pid=\d+/, 12000);
  await wakeLogin(router);
});
