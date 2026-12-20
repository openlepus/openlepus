import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdtemp, open, readFile, rm } from "node:fs/promises";
import test from "node:test";
import { gunzipSync, gzipSync } from "node:zlib";
import { seedData, seedSettings } from "./firmware-disk.mjs";
import { boot, browserInstall, direct, firmware, firmwareName, images, slotHandoff } from "./router-lab.mjs";
import { traceSteps } from "./trace-steps.mjs";

assert(firmware && !browserInstall, "Run fallback checks on an installed EFI image");

// Reproduce disk states at independent power boundaries, before QEMU opens the copy.
const faults = ["interrupted","invalid","unavailable"];
if (direct) faults.push("reset","bad request","archive");
for (const fault of faults) {
  test(firmwareName + " fallback after " + fault, t => traceSteps(t, "firmware", async mark => {
    const dir = await mkdtemp("/tmp/openlepus-boot-");
    t.after(() => rm(dir, {recursive:true,force:true}));
    const image = dir + "/state.img";
    execFileSync("cp", ["--sparse=always", images+"/factory.img", image]);
    const disk = await open(image,"r+");
    await seedSettings(dir,disk);
    let payload = (await readFile(images+"/test-2.olst")).subarray(256);
    const kernelSize = payload.readUInt32LE(4);
    const offset = 512 + Math.ceil(kernelSize/512)*512;
    if (fault === "archive") payload[payload.length-1] ^= 1;
    if (fault === "invalid") payload.fill(0,512,1024);
    if (fault === "unavailable") {
      // Leave PID 1 running, but remove the management executable from newc.
      const archive = gunzipSync(payload.subarray(offset));
      let pos = 0;
      while (true) {
        assert.equal(archive.toString("ascii",pos,pos+6),"070701");
        const field = i => parseInt(archive.toString("ascii",pos+i,pos+i+8),16);
        const name = archive.toString("ascii",pos+110,pos+109+field(94));
        const installedNative = process.env.OPENLEPUS_INSTALLED_NATIVE !== "0";
        if (name === (installedNative ? "sbin/manager" : "router")) {
          archive.write(installedNative ? "sbin/missing" : "absent",pos+110);
          break;
        }
        assert.notEqual(name,"TRAILER!!!");
        pos = ((pos+110+field(94)+3)&~3) + ((field(54)+3)&~3);
      }
      const gzip = gzipSync(archive,{level:1});
      const size = Math.ceil(gzip.length/512)*512;
      payload = Buffer.concat([payload.subarray(0,offset),gzip,Buffer.alloc(size-gzip.length)]);
      payload.writeUInt32LE(size,8);
      if (direct) createHash("sha256").update(payload.subarray(offset)).digest().copy(payload,64);
    }
    await disk.write(payload,0,fault==="interrupted" ? 4096 : payload.length,97*1048576);
    if (fault==="reset") {
      await disk.write("BOK!",8*512);
      await disk.write("AOK!",9*512);
    } else if (fault!=="interrupted") {
      await disk.write(fault==="bad request" ? "XOK!" : "BOK!",9*512);
    }
    await disk.sync();
    await disk.close();
    const checkData = direct ? await seedData(dir) : null;
    const start = () => {
      mark("boot");
      return boot(t,dir,"router",[["wan","01:01"],["lan","02:01"]]);
    };
    let router = start();
    if (fault==="reset") {
      await router.expect(slotHandoff("A", 1));
      mark("trial-a");
      await router.expect(/routing ready/);
      await router.stop();
      router = start();
    } else if (fault!=="interrupted" && fault!=="bad request") {
      await router.expect(direct ? /checking slot B trial=1/ : /OpenLepus EFI: selected slot B/);
      mark("trial-b-check");
    }
    if (direct && (fault === "invalid" || fault === "archive")) {
      // Prove the digest check rejected B before handoff. A damaged kernel
      // header could otherwise fail later in LoadImage and still fall back.
      const kernel = fault === "invalid";
      const bytes = kernel ? payload.subarray(512,512+kernelSize) : payload.subarray(offset);
      const actual = createHash("sha256").update(bytes).digest("hex");
      const expected = (kernel ? payload.subarray(32,64) : payload.subarray(64,96)).toString("hex");
      assert.notEqual(actual,expected);
      await router.expect(new RegExp("sha256 for .*" + actual + " != " + expected));
      await router.expect(/OpenLepus EFI: failed slot B/);
      mark("rejected-b");
    }
    if (fault==="unavailable") {
      await router.expect(/init: reaped .*status=127/);
      mark("exit", 127);
      await router.expect(/init: unconfirmed trial expired/,120000);
      mark("trial-expired");
    }
    if (direct) await router.expect(slotHandoff(fault === "reset" ? "B" : "A", 0));
    else await router.expect(/OpenLepus EFI: selected slot A/);
    mark(fault === "reset" ? "fallback-b" : "fallback-a");
    await router.expect(/routing ready/);
    mark("routing");
    const client = boot(t,dir,"client",[["lan","02:02"]],0);
    await client.expect(/gateway=10\.42\.7\.1 /);
    mark("saved-lan");
    const check = await open(image,"r");
    const record = Buffer.alloc(4);
    await check.read(record,0,4,9*512);
    await check.close();
    assert.equal(record.readUInt32LE(),0);
    mark("trial-cleared");
    if (checkData) {
      await router.stop();
      await checkData();
    }
  }));
}
