import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, stat } from "node:fs/promises";
import { get } from "node:https";
import test from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { buildPath } from "./artifacts.mjs";
import { bootR3, hardwareGmac } from "./bpi-r3.mjs";
import { checkHardwareLayout } from "./device-archive.mjs";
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
  for (const [, pid, parent, role, rest] of table.matchAll(/^\s*(\d+)\s+(\d+)\s+\/sbin\/(dhcpd|dnsd|httpd|manager|network|ntpd)\b([^\r\n]*)/gm)) {
    if (role === "network" || role === "manager") {
      assert.equal(rest.trim(), "", "unexpected arguments for " + role);
    }
    assert(!roles[role], "duplicate " + role);
    roles[role] = {pid, parent};
  }
  assert.deepEqual(Object.keys(roles).sort(), ["dhcpd","dnsd","httpd","manager","network","ntpd"]);
  assert.equal(roles.manager.pid, router.manager());
  assert.equal(roles.manager.parent, "1");
  assert.equal(roles.network.parent, "1");
  for (const name of ["dhcpd","dnsd","httpd","ntpd"]) assert.equal(roles[name].parent, roles.network.pid);
  router.send("echo NATIVE; /sbin/lepus ps; /sbin/lepus free; /sbin/lepus uptime; /sbin/lepus df; /sbin/lepus df /run; grep MemTotal /proc/meminfo; echo NATIVE-END");
  const [, native] = await router.expect(/\nNATIVE\r?\n([\s\S]*?)\nNATIVE-END\r?\n/, 10000);
  for (const [role, {pid, parent}] of Object.entries(roles)) {
    assert.match(native, new RegExp("^" + pid + "\\t" + parent + "\\t[^\\r\\n]*\\t" + role + "\\r?$", "m"));
  }
  assert.match(native, /Memory total: [1-9]\d* bytes/);
  assert.match(native, /Uptime: \d+ s/);
  assert.match(native, /\/\t\d+\t\d+\t\d+/);
  assert.match(native, /\/run\t\d+\t\d+\t\d+/);
  assert.equal(BigInt(native.match(/Memory total: (\d+) bytes/)[1]),
    BigInt(native.match(/MemTotal:\s*(\d+) kB/)[1]) * 1024n);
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
  assert(archive.includes(await readFile(buildPath("aarch64/lepus-serial"))));
  assert(!archive.includes("bin/lsh\0"));
  const card = checkDeviceIdentity(identity, archive);
  const passwordPath = buildPath(identity, "serial-password");
  const password = (await readFile(passwordPath, "utf8")).trim();
  assert.equal((await stat(passwordPath)).mode & 0o777, 0o600);
  assert(/^[0-9a-f]{48}$/.test(password));
  assert(password !== card.password && !archive.includes(password), "serial password must stay private and independent");
  const ca = await readFile(buildPath(identity, "server.crt"));
  const port = await loopbackPort();
  const router = await bootR3(t, dir, {port, serialRescue:true, wanDhcp:true, echoPeer:true});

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
  router.send("echo SOCKETS; /sbin/lepus ss; echo PROC-TCP; cat /proc/net/tcp; echo PROC-UDP; cat /proc/net/udp; echo SOCKETS-END");
  const [, socketText] = await router.expect(/\nSOCKETS\r?\n([\s\S]*?)\nSOCKETS-END\r?\n/, 15000);
  const [native, proc] = socketText.split(/\r?\nPROC-TCP\r?\n/);
  assert(proc, "independent kernel TCP and UDP readings");
  t.diagnostic("Native socket snapshot: " + native);
  const [tcp, udp] = proc.split(/\r?\nPROC-UDP\r?\n/);
  assert(udp, "independent kernel UDP reading");
  for (const [protocol, table, state, requiredPort] of [["tcp", tcp, "0A", 443], ["udp", udp, "07", 53]]) {
    let found = false;
    for (const line of table.split("\n").slice(1)) {
      const fields = line.trim().split(/\s+/);
      if (fields.length < 4 || fields[3] !== state) continue;
      const [address, port] = fields[1].split(":");
      if (parseInt(port,16) !== requiredPort) continue;
      found = true;
      const ip = address.match(/../g).reverse().map(byte => parseInt(byte, 16)).join(".");
      const expected = `${protocol}\t${ip}\t${parseInt(port,16)}`;
      assert(native.split(/\r?\n/).includes(expected), `missing ${expected}`);
    }
    assert(found, `kernel reports ${protocol} port ${requiredPort}`);
  }
  router.send("busybox grep -F 'Copyright (c) 2026 MoonNetlink contributors' /usr/share/licenses/moonnetlink/LICENSE; echo NOTICE-$?");
  await router.expect([/Copyright \(c\) 2026 MoonNetlink contributors/, /NOTICE-0/], 10000);
  router.send("/sbin/lepus help; /sbin/lepus version; /sbin/lepus dmesg | grep -m1 'Machine model'");
  await router.expect([/Commands: help/, /OpenLepus \(release unavailable\)/, /Machine model: Bananapi BPI-R3/], 10000);
  router.send("echo LINKS; /sbin/lepus ip link; echo ADDRS; /sbin/lepus ip addr; echo ROUTES; /sbin/lepus ip route; echo NEIGH; /sbin/lepus ip neigh; echo VIEWS-END");
  const [, views] = await router.expect(/\nLINKS\r?\n([\s\S]*?)\nVIEWS-END\r?\n/, 15000);
  assert.match(views, /name=lan0\b/);
  assert.match(views, /name=wan\b/);
  assert.match(views, /address=10\.42\.0\.1\/24/);
  assert.match(views, /destination=10\.42\.0\.0\/24/);
  router.send("/sbin/lepus ip link delete; echo READONLY-$?");
  await router.expect(/READONLY-64/, 10000);
  router.send("echo PING-BEGIN; cat /proc/sys/net/ipv4/ping_group_range; /sbin/lepus ping 127.0.0.1; echo PING-$?; /sbin/lepus ping 127.0.0.999; echo BADPING-$?; echo PING-END");
  const [, ping] = await router.expect(/\nPING-BEGIN\r?\n([\s\S]*?)\nPING-END\r?\n/, 10000);
  assert.match(ping, /(?:^|\n)0\s+0\r?\n/);
  assert.match(ping, /Reply from 127\.0\.0\.1: \d+ ms/);
  assert.match(ping, /PING-0/);
  assert.match(ping, /Diagnostic unavailable:.*echo socket failed/);
  assert.match(ping, /BADPING-1/);
  router.send("echo DNS-BEGIN; /sbin/lepus nslookup ready.openlepus.test 10.42.0.1; echo DNS-$?; /sbin/lepus nslookup missing.lan.test 10.42.0.1; echo MISSING-$?; echo DNS-END");
  const [, dns] = await router.expect(/\nDNS-BEGIN\r?\n([\s\S]*?)\nDNS-END\r?\n/, 15000);
  assert.match(dns, /Resolver: 10\.42\.0\.1/);
  assert.match(dns, /DNS-0/);
  assert.match(dns, /DNS response code 3/);
  assert.match(dns, /MISSING-1/);
  router.send("/sbin/lepus df /does-not-exist; echo FAILED-$?; /sbin/lepus free extra; echo INVALID-$?");
  await router.expect([/filesystem reading unavailable/, /FAILED-1/, /INVALID-64/], 10000);
  const mac = await hardwareGmac();
  router.send("echo MAC-$(cat /sys/class/net/eth0/address)-END");
  await router.expect(new RegExp("\\nMAC-" + mac + "-END\\r?\\n"), 5000);
  router.send("uname -r; free -m; pstree -p 1");
  await router.expect([/6\.18\.67/, /Mem:/, /network/], 15000);
  router.send("for i in 1 2 3 4 5 6 7 8 9 10; do ip -4 addr show dev wan | grep -q 192.0.2.40 && break; sleep 1; done; echo ADDR; ip -4 addr show dev wan; ip route; echo END");
  const [, state] = await router.expect(/\nADDR\r?\n([\s\S]*?)\nEND\r?\n/, 10000);
  t.diagnostic(state);
  assert.match(state, /inet 192\.0\.2\.40\/24/);
  assert.match(state, /default via 192\.0\.2\.2 dev wan/);
  router.send("echo DNS-PEER-BEGIN; /sbin/lepus nslookup lab.test 192.0.2.2; echo DNS-PEER-$?; echo DNS-PEER-END");
  const [, peerDns] = await router.expect(/\nDNS-PEER-BEGIN\r?\n([\s\S]*?)\nDNS-PEER-END\r?\n/, 15000);
  assert.match(peerDns, /lab\.test A 192\.0\.2\.77/);
  assert.match(peerDns, /lab\.test AAAA \[2001:db8::77\]/);
  assert.match(peerDns, /DNS-PEER-0/);
  assert.equal(router.upstream.dnsQueries, 2, "independent peer must answer A and AAAA queries");
  router.send("echo PEER-BEGIN; /sbin/lepus ping 192.0.2.2; echo PEER-$?; echo PEER-END");
  const [, peerPing] = await router.expect(/\nPEER-BEGIN\r?\n([\s\S]*?)\nPEER-END\r?\n/, 10000);
  assert.match(peerPing, /Reply from 192\.0\.2\.2: \d+ ms/);
  assert.match(peerPing, /PEER-0/);
  assert.equal(router.upstream.echoes, 1, "independent peer must receive the echo request");
  router.upstream.echoEnabled = false;
  router.send("echo SILENT-BEGIN; /sbin/lepus ping 192.0.2.2; echo SILENT-$?; echo SILENT-END");
  const [, silentPing] = await router.expect(/\nSILENT-BEGIN\r?\n([\s\S]*?)\nSILENT-END\r?\n/, 10000);
  assert.match(silentPing, /No reply from 192\.0\.2\.2/);
  assert.match(silentPing, /SILENT-1/);
  assert.equal(router.upstream.echoRequests, 2, "silent probe must still reach the independent peer");
  assert.equal(router.upstream.echoes, 1);
  const acknowledgements = router.upstream.acks;
  router.send("test ! -e /run/wan.pid && echo WAN-NATIVE");
  await router.expect(/\nWAN-NATIVE\r?\n/, 5000);
  // The independent peer advertises T1=20 seconds. Observe a real renewal;
  // the native client has no external process to signal.
  for (let i=0;i<350 && router.upstream.acks===acknowledgements;i++) await delay(100);
  assert(router.upstream.acks > acknowledgements, "WAN renewal must receive a new ACK");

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
  const replacement = await router.expect(/init: started pid=(\d+)\r?\n/, 18000);
  assert.notEqual(replacement[1], pid);
  await expectWeb(port, card, ca);
  const after = await servicePids(router);
  assert.deepEqual(after, {...before, manager:{pid:replacement[1], parent:"1"}});

  // Even root with a plausible role environment and full worker arguments
  // is not the authorized controller parent.
  router.send("OPENLEPUS_ROLE=router OPENLEPUS_SERVICES=native OPENLEPUS_LAN=lan0 OPENLEPUS_WAN=wan /sbin/dhcpd --pid-file=/run/dhcp.pid lan0 10.42.0.1 255.255.255.0 10.42.0.100 10.42.0.150; echo DIRECT-DHCP-$?");
  await router.expect(/DIRECT-DHCP-64/, 10000);

  // The controller owns one independent process per service. Interrupt each
  // worker and require a new PID while every other role and Web remain live.
  let stable = after;
  for (const [role, file] of [["dhcpd", "dhcp"], ["dnsd", "dns"], ["httpd", "https"], ["ntpd", "ntp"]]) {
    const old = stable[role].pid;
    router.send(`kill -9 ${old}; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do p=$(cat /run/${file}.pid 2>/dev/null); [ -n "$p" ] && [ "$p" != ${old} ] && kill -0 "$p" 2>/dev/null && break; sleep 1; done; echo RESTART-${role}-$p`);
    const replaced = await router.expect(new RegExp(`RESTART-${role}-(\\d+)\\r?\\n`), 25000);
    assert.notEqual(replaced[1], old, `${role} must restart`);
    await expectWeb(port, card, ca);
    const current = await servicePids(router);
    for (const name of Object.keys(stable)) {
      if (name === role) assert.notEqual(current[name].pid, old, name);
      else assert.deepEqual(current[name], stable[name], `${name} must remain independent`);
    }
    t.diagnostic(`${role} restarted independently`);
    stable = current;
  }
  const oldNetwork = stable.network.pid;
  router.expectExit(oldNetwork);
  router.send("kill -9 " + oldNetwork);
  await router.expect(new RegExp("init: reaped pid=" + oldNetwork + " status="), 15000);
  const controller = await router.expect(/init: owner pid=(\d+)\r?\n/, 20000);
  assert.notEqual(controller[1], oldNetwork);
  await router.expect(/routing ready wan=wan lan=lan0/, 30000);
  await expectWeb(port, card, ca);
  const recovered = await servicePids(router);
  assert.equal(recovered.network.pid, controller[1]);
  assert.deepEqual(recovered.manager, stable.manager);
  for (const role of ["dhcpd", "dnsd", "httpd", "ntpd"]) {
    assert.notEqual(recovered[role].pid, stable[role].pid, `${role} follows the replaced controller`);
  }
  t.diagnostic("network controller and dependent workers recovered");

  router.send("exit");
  await router.expect(/init: serial rescue pid=\d+/, 12000);
  await wakeLogin(router);
  await router.stop();
  const cold = await bootR3(t, dir, {serialRescue:true, wanDhcp:true});
  await wakeLogin(cold);
  cold.send("root");
  await cold.expect(/Password: /, 5000);
  cold.send(password);
  await cold.expect(/(?:^|\n)(?:\/|~) # /, 10000);
  cold.send("echo MAC-$(cat /sys/class/net/eth0/address)-END");
  await cold.expect(new RegExp("\\nMAC-" + mac + "-END\\r?\\n"), 5000);
  cold.send("sleep 4; ip -4 addr show dev wan; ldd /bin/busybox; echo VERIFIED");
  await cold.expect([/inet 192\.0\.2\.40\/24/, /libc.musl-aarch64.so.1/, /\nVERIFIED\r?\n/], 15000);
  // Replace the authenticated rescue shell in-place, then kill that same
  // session. Native shell crash recovery has its own maintenance-image test.
  cold.send("(sleep 2; kill -9 $$) & exec /bin/sh");
  await cold.expect(/(?:^|\n)(?:\/|~) # /, 10000);
  await cold.expect(/init: serial rescue pid=\d+/, 15000);
  await wakeLogin(cold);
  cold.send("root");
  await cold.expect(/Password: /, 5000);
  cold.send(password);
  await cold.expect(/(?:^|\n)(?:\/|~) # /, 10000);
  cold.send("exit");
  await cold.stop();

  // A fresh private card has no upstream peer or cached WAN lease. A routing
  // error must remain distinct from a probe that reached a silent peer.
  const offlineDir = await mkdtemp("/tmp/openlepus-r3-offline-");
  t.after(() => rm(offlineDir, {recursive:true, force:true}));
  const offlinePort = await loopbackPort();
  const offline = await bootR3(t, offlineDir, {port:offlinePort, serialRescue:true});
  await wakeLogin(offline);
  offline.send("root");
  await offline.expect(/Password: /, 5000);
  offline.send(password);
  await offline.expect(/(?:^|\n)(?:\/|~) # /, 10000);
  offline.send("echo OFFLINE-BEGIN; /sbin/lepus ping 192.0.2.2; echo OFFLINE-$?; echo OFFLINE-END");
  const [, offlinePing] = await offline.expect(/\nOFFLINE-BEGIN\r?\n([\s\S]*?)\nOFFLINE-END\r?\n/, 10000);
  assert.match(offlinePing, /Diagnostic unavailable:.*echo socket failed/);
  assert.match(offlinePing, /OFFLINE-1/);
  assert.doesNotMatch(offlinePing, /No reply from/);
  await expectWeb(offlinePort, card, ca);
  offline.send("exit");
});
