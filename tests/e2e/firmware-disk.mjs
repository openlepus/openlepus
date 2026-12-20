import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { mkdir, open, readFile, writeFile } from "node:fs/promises";
import { direct, efiFirmware } from "./router-lab.mjs";
import { initialWired } from "./wired-settings.mjs";

export async function region(image,offset,length) {
  const file = await open(image,"r");
  try {
    const data = Buffer.alloc(length);
    assert.equal((await file.read(data,0,length,offset)).bytesRead,length);
    return data;
  } finally {
    await file.close();
  }
}

// Work on an offline copy of vda1, never mount a host device. ext4 changes
// its journal and mount counters, so compare file contents, not raw sectors.
export async function seedData(dir) {
  const file = dir+"/data.ext4";
  const token = randomBytes(32).toString("hex");
  const image = dir+"/state.img";
  await writeFile(file,await region(image,1048576,16*1048576));
  await writeFile(dir+"/sample",token);
  execFileSync("debugfs",["-w","-R","write sample /history","data.ext4"],{cwd:dir,stdio:"pipe"});
  const disk = await open(image,"r+");
  try {
    const data = await readFile(file);
    assert.equal(data.length,16*1048576);
    assert.equal((await disk.write(data,0,data.length,1048576)).bytesWritten,data.length);
  } finally { await disk.close(); }
  const check = async () => {
    await writeFile(file,await region(image,1048576,16*1048576));
    assert.equal(execFileSync("debugfs",["-R","cat /history",file],{encoding:"utf8",stdio:"pipe"}),token);
  };
  await check();
  return check;
}

// Saved LAN is observable via DHCP after rollback. For factory reset keep
// the login address stable, but change the lease range and wireless name.
export async function seedSettings(dir,disk,reset=false) {
  await mkdir(dir+"/seed");
  if (reset) {
    await writeFile(dir+"/seed/wireless",JSON.stringify({
      enabled:true,ssid:"Before-Reset",password:randomBytes(16).toString("hex"),
    }));
  }
  const subnet = reset ? "10.42.0." : "10.42.7.";
  await writeFile(dir+"/seed/settings",JSON.stringify({
    ...initialWired, lan:subnet+"1", first:subnet+"100", last:subnet+(reset?"149":"150"),
  }));
  execFileSync("mkfs.ext4",["-q","-F","-d",dir+"/seed",dir+"/settings","32M"]);
  await disk.write(await readFile(dir+"/settings"),0,32*1048576,17*1048576);
}

export async function deviceData(image) {
  const identity = await region(image,65536,65536);
  assert(identity.includes("etc/device-id"));
  assert(identity.includes("sim-radio-v1"));
  const hash = createHash("sha256").update(identity);
  if (efiFirmware && !direct) hash.update(await region(image,145*1048576,48*1048576));
  return hash.digest("hex");
}

export async function systemSlots(image) {
  const hash = createHash("sha256");
  for (const offset of [49,97]) hash.update(await region(image,offset*1048576,48*1048576));
  return hash.digest("hex");
}
