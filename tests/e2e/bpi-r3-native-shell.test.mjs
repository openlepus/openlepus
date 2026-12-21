import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {chmod, mkdtemp, open, readFile, rm, stat, symlink, mkdir, writeFile} from "node:fs/promises";
import {gunzipSync, gzipSync} from "node:zlib";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";
import {auditBusybox} from "./image-busybox-audit.mjs";
import {checkCommandArchive} from "./command-archive.mjs";
import {bootR3} from "./bpi-r3.mjs";
import { checkHardwareLayout } from "./device-archive.mjs";
import {loopbackPort} from "./loopback.mjs";
import {expectWeb} from "./web-api.mjs";

test("serial variants retain their own archive and disk", async () => {
  for (const variant of ["rescue", "native-shell"]) {
    const archive = await readFile(buildPath(`device-hardware-${variant}/boot.cpio`));
    if (variant === "native-shell") assert.deepEqual(auditBusybox(archive), []);
    const disk = await open(buildPath(`bpi-r3/hardware-${variant}-disk/sd.img`), "r");
    try {
      const header = Buffer.alloc(64);
      assert.equal((await disk.read(header, 0, header.length, 128 * 1024 * 1024)).bytesRead, header.length);
      assert.equal(header.readUInt32BE(0), 0x27051956);
      const size = header.readUInt32BE(12);
      assert(size > 0 && size <= 128 * 1024 * 1024);
      const compressed = Buffer.alloc(size);
      assert.equal((await disk.read(compressed, 0, size, 128 * 1024 * 1024 + 64)).bytesRead, size);
      assert.deepEqual(gunzipSync(compressed), archive, `${variant} disk archive`);
    } finally { await disk.close(); }
  }
});

test("native UART login enters the shared ELF and requires fresh authentication on exit", {timeout:180000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-native-shell-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const filename = buildPath("device-hardware-native-shell/boot.cpio");
  const archive = await readFile(filename);
  await checkCommandArchive(archive, "maintenance", "board-init");
  const list = checkHardwareLayout(archive);
  assert(list.includes("bin/lsh"));
  assert(!list.includes("bin/lepus-shell"));
  assert(!list.includes("bin/lepus-login"));
  assert(!list.includes("bin/login"));
  assert(!list.includes("bin/busybox"));
  assert(list.includes("etc/lepus-serial-credential"));
  const links = ["bin/lsh", "bin/uptime", "bin/cat", "sbin/service"];
  for (const link of links) assert(list.includes(link), link);
  execFileSync("cpio", ["-id", "--quiet", "-F", filename, ...links, "sbin/lepus", "init", "sbin/init"], {cwd:dir});
  const [shell, service] = await Promise.all([stat(dir + "/bin/lsh"), stat(dir + "/sbin/lepus")]);
  assert.equal(shell.dev, service.dev);
  assert.equal(shell.ino, service.ino);
  for (const link of links) {
    const entry = await stat(dir + "/" + link);
    assert.equal(entry.dev, service.dev, link);
    assert.equal(entry.ino, service.ino, link);
  }
  const [boot, init] = await Promise.all([stat(dir + "/init"), stat(dir + "/sbin/init")]);
  assert.equal(boot.dev, init.dev);
  assert.equal(boot.ino, init.ino);
  assert.deepEqual(await readFile(dir + "/sbin/lepus"), await readFile(buildPath("aarch64/lepus-maintenance")));
  for (const path of ["bin/sh", "sbin/serial-rescue"]) assert(!list.includes(path), path);
  const password = (await readFile(buildPath("device-hardware-native-shell/serial-password"), "utf8")).trim();
  const vm = await bootR3(t, dir, {serialRescue:true, nativeShell:true});
  async function login(secret) {
    const wake = setInterval(() => vm.send(""), 500);
    try {
      vm.send("");
      await vm.expect(/login: /, 15000);
    } finally { clearInterval(wake); }
    vm.send("root");
    await vm.expect(/Password: /, 5000);
    vm.send(secret);
  }
  // Keep the same generated format so this exercises the credential verifier,
  // rather than only the input-format rejection path.
  const rejectedPassword = (password[0] === "0" ? "1" : "0") + password.slice(1);
  await login(rejectedPassword);
  const [, rejectedOutput] = await vm.expect(/^([\s\S]*?)Login incorrect/, 10000);
  assert(!rejectedOutput.includes(rejectedPassword), "password must not be echoed on UART");
  // The failed attempt automatically emits a new prompt after its delay.
  const retryStarted = performance.now();
  await vm.expect(/login: /, 10000);
  assert(performance.now() - retryStarted >= 1500, "failed authentication must delay the next prompt");
  vm.send("not-root");
  await vm.expect(/Password: /, 5000);
  vm.send(password);
  const [, rejectedUser] = await vm.expect(/^([\s\S]*?)Login incorrect/, 10000);
  assert(!rejectedUser.includes(password), "valid credentials must remain hidden for an invalid username");
  await vm.expect(/login: /, 10000);
  vm.send("root");
  await vm.expect(/Password: /, 5000);
  const oversized = "a".repeat(129);
  vm.send(oversized);
  const [, rejectedLong] = await vm.expect(/^([\s\S]*?)Login incorrect/, 10000);
  assert(!rejectedLong.includes(oversized), "oversized input must remain hidden");
  await vm.expect(/login: /, 10000);
  vm.send("root");
  await vm.expect(/Password: /, 5000);
  vm.send(password);
  const [, authenticated] = await vm.expect(/^([\s\S]*?)lepus> /, 10000).catch(error => {
    t.diagnostic("UART after authentication: " + vm.pendingOutput().replaceAll(password, "<credential>"));
    throw error;
  });
  assert(!authenticated.includes(password), "successful password must not be echoed");
  vm.send("status");
  await vm.expect([/Executable: \/bin\/lsh/, /Memory total: \d+ bytes/, /\r?\n\r\x1b\[Klepus> /], 10000);
  vm.send("up\t");
  await vm.expect([/Uptime: \d+ s/, /\r?\n\r\x1b\[Klepus> /], 10000);
  vm.send("\x1b[A");
  await vm.expect(/Uptime: \d+ s/, 10000);
  await vm.expect(/\r?\n\r\x1b\[Klepus> /, 10000);
  vm.send("ss\t");
  await vm.expect([/PROTO\tADDRESS\tPORT/, /\r?\n\r\x1b\[Klepus> /], 10000);
  vm.send("discard\x03status");
  await vm.expect(/Memory total: \d+ bytes/, 10000);
  await vm.expect(/\r?\n\r\x1b\[Klepus> /, 10000);
  vm.send("service status");
  await vm.expect(/Controller observation: current/, 10000);
  await vm.expect(/\r?\n\r\x1b\[Klepus> /, 10000);
  vm.send("logs");
  const [logResult] = await vm.expect([/(?:Network: [^\r\n]+)\r?\n/, /\r?\n\r\x1b\[Klepus> /], 10000);
  t.diagnostic(logResult[0]);
  assert.match(logResult[0], /stale=/);
  vm.send("sh");
  await vm.expect([/Unsupported command/, /\r?\n\r\x1b\[Klepus> /], 5000);
  vm.send("exit");
  await vm.expect(/init: serial rescue pid=\d+/, 15000);
  await login(rejectedPassword);
  const [, rejectedAgain] = await vm.expect(/^([\s\S]*?)Login incorrect/, 10000);
  if (rejectedAgain.includes(rejectedPassword)) {
    t.diagnostic("UART after password prompt: " + rejectedAgain.replaceAll(rejectedPassword, "<test-password>"));
  }
  assert(!rejectedAgain.includes(rejectedPassword), "password must stay hidden after logout");
  await vm.expect(/login: /, 10000);
  vm.send("root");
  await vm.expect(/Password: /, 5000);
  vm.send(password);
  const [, authenticatedAgain] = await vm.expect(/^([\s\S]*?)lepus> /, 10000);
  assert(!authenticatedAgain.includes(password), "successful password must stay hidden after logout");
  // A fresh authenticated session must not inherit the previous command.
  vm.send("\x1b[A");
  await vm.expect(/\r?\n\r\x1b\[Klepus> /, 5000);
  vm.send("uptime");
  await vm.expect(/Uptime: \d+ s/, 10000);
  await vm.expect(/\r?\n\r\x1b\[Klepus> /, 10000);
  vm.send("exit");
});

test("cancelling native login requires a fresh session", {timeout:180000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-native-cancel-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const password = (await readFile(buildPath("device-hardware-native-shell/serial-password"), "utf8")).trim();
  const vm = await bootR3(t, dir, {serialRescue:true, nativeShell:true});
  async function prompt() {
    const wake = setInterval(() => vm.send(""), 500);
    try { vm.send(""); await vm.expect(/login: /, 15000); } finally { clearInterval(wake); }
  }
  await prompt();
  vm.send("\x03");
  await vm.expect(/init: serial rescue pid=\d+\r?\n/, 15000);
  await prompt();
  vm.send("root");
  await vm.expect(/Password: /, 5000);
  const fragment = "private-fragment";
  vm.send(fragment + "\x03");
  const [, cancelled] = await vm.expect(/^([\s\S]*?)init: serial rescue pid=\d+\r?\n/, 15000);
  assert(!cancelled.includes(fragment), "cancelled password input must not be echoed");
  await prompt();
  vm.send("root");
  await vm.expect(/Password: /, 5000);
  vm.send(password);
  await vm.expect(/lepus> /, 10000);
  vm.send("exit");
});

// Mutate only the disposable SD copy. The helper restores the original /init
// before PID 1 runs it, then kills the authenticated shell from a separate process.
async function injectShellFault(disk, dir, archive, fixture = "native-shell-fault.c") {
  const originalInit = execFileSync("cpio", ["-i", "--quiet", "--to-stdout", "init"], {input:archive});
  await writeFile(dir + "/init.real", originalInit, {mode:0o755});
  execFileSync("clang", ["--target=aarch64-linux-musl", "-fuse-ld=lld", "-Os", "-fno-builtin",
    "-fno-stack-protector", "-nostdlib", "-static", "-Wl,-e,_start",
    "tests/e2e/" + fixture, "-o", dir + "/init"]);
  await chmod(dir + "/init", 0o755);
  const overlay = execFileSync("cpio", ["-o", "-H", "newc", "--owner=0:0", "--quiet"],
    {cwd:dir, input:"init.real\ninit\n"});
  await writeOverlay(disk, archive, overlay);
}

async function writeOverlay(disk, archive, overlay) {
  const compressed = gzipSync(Buffer.concat([archive, overlay]), {level:9});
  const card = await open(disk, "r+");
  try {
    const offset = 128 * 1024 * 1024;
    const old = Buffer.alloc(64);
    assert.equal((await card.read(old, 0, 64, offset)).bytesRead, 64);
    assert.equal(old.readUInt32BE(0), 0x27051956);
    assert(compressed.length <= 128 * 1024 * 1024 - 64, "fixture exceeds the ramdisk region");
    const crc = data => {
      let value = 0xffffffff;
      for (const byte of data) {
        value ^= byte;
        for (let i=0; i<8; i++) value = (value >>> 1) ^ ((value & 1) ? 0xedb88320 : 0);
      }
      return (value ^ 0xffffffff) >>> 0;
    };
    const header = Buffer.alloc(64);
    header.writeUInt32BE(0x27051956, 0);
    header.writeUInt32BE(compressed.length, 12);
    header.writeUInt32BE(crc(compressed), 24);
    Buffer.from([5,22,3,1]).copy(header, 28);
    header.writeUInt32BE(crc(header), 4);
    // The test archive may be larger than the original. Update both redundant
    // U-Boot environments in this private card to read its complete payload.
    const sectors = Math.ceil((header.length + compressed.length) / 512).toString(16);
    for (const envOffset of [0x400000, 0x440000]) {
      const env = Buffer.alloc(0x40000);
      assert.equal((await card.read(env, 0, env.length, envOffset)).bytesRead, env.length);
      assert.equal(env.readUInt32LE(0), crc(env.subarray(5)));
      const end = env.indexOf(0, 5);
      const command = env.subarray(5, end).toString("ascii");
      const changed = command.replace(/mmc read 0x50000000 0x40000 0x[0-9a-f]+/,
        `mmc read 0x50000000 0x40000 0x${sectors}`);
      assert.notEqual(changed, command, "expected ramdisk read command");
      let last = env.length - 1;
      while (last >= end && env[last] === 0) last--;
      const entries = Buffer.concat([Buffer.from(changed), env.subarray(end, last + 1), Buffer.alloc(2)]);
      assert(entries.length <= env.length - 5);
      env.fill(0, 5);
      entries.copy(env, 5);
      env.writeUInt32LE(crc(env.subarray(5)), 0);
      await card.write(env, 0, env.length, envOffset);
    }
    await card.write(header, 0, header.length, offset);
    await card.write(compressed, 0, compressed.length, offset + 64);
  } finally { await card.close(); }
}

test("native UART requires fresh authentication after the shell is killed", {timeout:180000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-native-fault-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const archive = await readFile(buildPath("device-hardware-native-shell/boot.cpio"));
  const password = (await readFile(buildPath("device-hardware-native-shell/serial-password"), "utf8")).trim();
  const vm = await bootR3(t, dir, {serialRescue:true, nativeShell:true,
    prepareDisk: disk => injectShellFault(disk, dir, archive)});
  async function prompt() {
    const wake = setInterval(() => vm.send(""), 500);
    try { vm.send(""); await vm.expect(/login: /, 15000); } finally { clearInterval(wake); }
  }
  await prompt(); vm.send("root"); await vm.expect(/Password: /, 5000); vm.send(password);
  await vm.expect(/lepus> /, 10000);
  await vm.expect(/FAULT-INJECT SIGKILL delivered/, 30000);
  await vm.expect(/init: serial rescue pid=\d+/, 15000);
  await prompt(); vm.send("root"); await vm.expect(/Password: /, 5000); vm.send("invalid-test-password");
  await vm.expect(/Login incorrect/, 10000);
  await vm.expect(/login: /, 10000); vm.send("root"); await vm.expect(/Password: /, 5000); vm.send(password);
  await vm.expect(/lepus> /, 10000);
  vm.send("uptime"); await vm.expect(/Uptime: \d+ s/, 10000);
  vm.send("exit");
});

test("native diagnostics survive a manager crash and Web recovers", {timeout:180000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-native-manager-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const identity = "device-hardware-native-shell";
  const archive = await readFile(buildPath(identity, "boot.cpio"));
  const password = (await readFile(buildPath(identity, "serial-password"), "utf8")).trim();
  const port = await loopbackPort();
  const vm = await bootR3(t, dir, {port, serialRescue:true, nativeShell:true,
    prepareDisk: disk => injectShellFault(disk, dir, archive, "native-manager-fault.c")});
  const previous = vm.manager();
  assert(previous, "manager PID was observed during boot");
  vm.expectExit(previous);
  const wake = setInterval(() => vm.send(""), 500);
  try { vm.send(""); await vm.expect(/login: /, 15000); } finally { clearInterval(wake); }
  vm.send("root");
  await vm.expect(/Password: /, 5000);
  vm.send(password);
  await vm.expect(/lepus> /, 10000);
  await vm.expect(/FAULT-INJECT MANAGER PAUSED/, 30000);
  vm.send("service status");
  await vm.expect(/Controller observation: current/, 6000);
  await vm.expect(/\r?\n\r\x1b\[Klepus> /, 6000);
  await vm.expect(/FAULT-INJECT MANAGER SIGKILL delivered/, 30000);
  const [, replacement] = await vm.expect(/init: started pid=(\d+)\r?\n/, 15000);
  assert.notEqual(replacement, previous, "supervisor started a replacement manager");
  vm.send("service status");
  await vm.expect(/Controller observation: current/, 10000);
  await expectWeb(port, identity);
  vm.send("exit");
});

test("ARM64 maintenance image executes diagnostic hard links and rejects forged roles", {timeout:180000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-direct-entry-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const archive = await readFile(buildPath("device-hardware-native-shell/boot.cpio"));
  const vm = await bootR3(t, dir, {serialRescue:true, nativeShell:true,
    prepareDisk: disk => injectShellFault(disk, dir, archive, "diagnostic-entry-guest.c")});
  const result = await vm.expect(/DIRECT-ENTRY: (PASS|FAIL)/, 30000);
  assert.equal(result[1], "PASS", "ARM64 hard-link command checks");
});


test("native login fails closed when its shell link is broken", {timeout:180000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-native-missing-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const archive = await readFile(buildPath("device-hardware-native-shell/boot.cpio"));
  await mkdir(dir + "/bin");
  await symlink("/sbin/not-present", dir + "/bin/lsh");
  const overlay = execFileSync("cpio", ["-o", "-H", "newc", "--owner=0:0", "--quiet"],
    {cwd:dir, input:"bin/lsh\n"});
  const port = await loopbackPort();
  const vm = await bootR3(t, dir, {port, serialRescue:true, nativeShell:true,
    prepareDisk: disk => writeOverlay(disk, archive, overlay)});
  const [, pid] = await vm.expect(/init: serial rescue pid=(\d+)\r?\n/, 15000);
  await vm.expect(new RegExp(`init: reaped pid=${pid} status=127`), 15000);
  vm.send("echo OPENLEPUS_UNEXPECTED_SHELL");
  await vm.rejectOutput(/login: |lepus> |(?:^|\n)(?:\/|~) # |(?:^|\n)OPENLEPUS_UNEXPECTED_SHELL\r?\n/, 3000);
  await expectWeb(port, "device-hardware-native-shell");
});

test("native login fails closed when its credential is missing", {timeout:180000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-native-credential-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const archive = await readFile(buildPath("device-hardware-native-shell/boot.cpio"));
  await mkdir(dir + "/etc");
  await symlink("/not-present", dir + "/etc/lepus-serial-credential");
  const overlay = execFileSync("cpio", ["-o", "-H", "newc", "--owner=0:0", "--quiet"],
    {cwd:dir, input:"etc/lepus-serial-credential\n"});
  const vm = await bootR3(t, dir, {serialRescue:true, nativeShell:true,
    prepareDisk: disk => writeOverlay(disk, archive, overlay)});
  const [, pid] = await vm.expect(/init: serial rescue pid=(\d+)\r?\n/, 15000);
  await vm.expect(new RegExp(`init: reaped pid=${pid} status=(?!0\\b)\\d+`), 15000);
  await vm.rejectOutput(/login: |lepus> |(?:^|\n)(?:\/|~) # /, 3000);
});

test("native login refuses a valid credential with unsafe permissions", {timeout:180000}, async t => {
  const dir = await mkdtemp("/tmp/openlepus-native-mode-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const archive = await readFile(buildPath("device-hardware-native-shell/boot.cpio"));
  const record = execFileSync("cpio", ["-i", "--quiet", "--to-stdout", "etc/lepus-serial-credential"], {input:archive});
  await mkdir(dir + "/etc");
  await writeFile(dir + "/etc/lepus-serial-credential", record, {mode:0o644});
  await chmod(dir + "/etc/lepus-serial-credential", 0o644);
  const overlay = execFileSync("cpio", ["-o", "-H", "newc", "--owner=0:0", "--quiet"],
    {cwd:dir, input:"etc/lepus-serial-credential\n"});
  const vm = await bootR3(t, dir, {serialRescue:true, nativeShell:true,
    prepareDisk: disk => writeOverlay(disk, archive, overlay)});
  const [, pid] = await vm.expect(/init: serial rescue pid=(\d+)\r?\n/, 15000);
  await vm.expect(new RegExp(`init: reaped pid=${pid} status=(?!0\\b)\\d+`), 15000);
  await vm.rejectOutput(/login: |lepus> |(?:^|\n)(?:\/|~) # /, 3000);
});
