import assert from "node:assert/strict";
import {mkdtemp, readFile, readdir, rm} from "node:fs/promises";
import test from "node:test";
import {buildPath} from "./artifacts.mjs";
import {bootR3, coldTf, enterDemoShell, checkTfWeb} from "./bpi-r3.mjs";
import {checkFreshState, checkRawTf} from "./bpi-r3-disk.mjs";
import {checkCommandArchive} from "./command-archive.mjs";
import {checkTfContents} from "./device-archive.mjs";
import {auditBusybox} from "./image-busybox-audit.mjs";
import {loopbackPort} from "./loopback.mjs";

test("local TF maintenance keeps a fresh identity and separate native console", {timeout:180000}, async t => {
  assert.equal(process.env.OPENLEPUS_BPI_R3_TARGET, "tf-local-native-shell");
  const dir = await mkdtemp("/tmp/openlepus-tf-maintenance-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const folder = buildPath("device-tf-local-native-shell");
  assert.deepEqual(await readdir(folder), ["boot.cpio"]);
  const archive = await readFile(folder + "/boot.cpio");
  assert.deepEqual(auditBusybox(archive), []);
  const inventory = await checkCommandArchive(archive, "maintenance", "board-init");
  await checkTfContents(inventory, {maintenance:true});
  const disk = buildPath("bpi-r3/tf-local-native-shell-disk/sd.img");
  checkFreshState(dir, disk);
  await checkRawTf(disk, archive);

  const port = await loopbackPort();
  const vm = await bootR3(t, dir, {serialInput:true, port});
  await enterDemoShell(vm);
  vm.send("status");
  await vm.expect([/Executable: \/bin\/lsh/, /Memory total: \d+ bytes/, /lepus> /], 10000);
  vm.send("exit");
  await vm.expect(/init: serial rescue pid=\d+/, 15000);
  await enterDemoShell(vm);
  vm.send("service status");
  await vm.expect(/Controller observation: current/, 10000);
  await checkTfWeb(port, vm.identity);
  await vm.stop();

  const next = await coldTf(t, dir);
  assert(next.id === vm.identity[1] && next.pin === vm.identity[2], "TF identity changed after console use");
});
