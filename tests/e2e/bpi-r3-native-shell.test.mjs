import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {mkdtemp, open, readFile, rm} from "node:fs/promises";
import {gunzipSync} from "node:zlib";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";
import {bootR3, checkHardwareLayout} from "./bpi-r3.mjs";

test("serial variants retain their own archive and disk", async () => {
  for (const variant of ["rescue", "native-shell"]) {
    const archive = await readFile(buildPath(`device-hardware-${variant}/boot.cpio`));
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
  const archive = await readFile(buildPath("device-hardware-native-shell/boot.cpio"));
  checkHardwareLayout(archive);
  const list = execFileSync("cpio", ["-it", "--quiet"], {input:archive, encoding:"utf8"}).trim().split("\n");
  assert(list.includes("bin/lepus-shell"));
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
  const rejectedPassword = "not-the-maintenance-password";
  await login(rejectedPassword);
  const [, rejectedOutput] = await vm.expect(/^([\s\S]*?)Login incorrect/, 10000);
  assert(!rejectedOutput.includes(rejectedPassword), "password must not be echoed on UART");
  // The failed login leaves a new prompt in the stream.
  vm.send("");
  await vm.expect(/login: /, 10000);
  vm.send("root");
  await vm.expect(/Password: /, 5000);
  vm.send(password);
  await vm.expect(/lepus> /, 10000);
  vm.send("status");
  await vm.expect([/Executable: \/sbin\/lepus/, /Memory total: \d+ bytes/, /\r?\n\r\x1b\[Klepus> /], 10000);
  vm.send("up\t");
  await vm.expect([/Uptime: \d+ s/, /\r?\n\r\x1b\[Klepus> /], 10000);
  vm.send("\x1b[A");
  await vm.expect(/Uptime: \d+ s/, 10000);
  await vm.expect(/\r?\n\r\x1b\[Klepus> /, 10000);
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
  assert(!rejectedAgain.includes(rejectedPassword), "password must stay hidden after logout");
  await vm.expect(/login: /, 10000);
  vm.send("root");
  await vm.expect(/Password: /, 5000);
  vm.send(password);
  await vm.expect(/lepus> /, 10000);
  // A fresh authenticated session must not inherit the previous command.
  vm.send("\x1b[A");
  await vm.expect(/\r?\n\r\x1b\[Klepus> /, 5000);
  vm.send("uptime");
  await vm.expect(/Uptime: \d+ s/, 10000);
  await vm.expect(/\r?\n\r\x1b\[Klepus> /, 10000);
  vm.send("exit");
});
