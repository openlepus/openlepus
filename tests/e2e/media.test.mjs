// The offline test firmware has no HTTP listener. Inject the staged upload and
// explicit operator choice into QEMU RAM. Only temporary files become disks.
import test from "node:test";
import { gunzipSync } from "node:zlib";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash, generateKeyPairSync, sign, verify } from "node:crypto";
import { mkdtempSync, openSync, closeSync, readFileSync, writeFileSync,
  writeSync, readSync, truncateSync, rmSync, statSync, readdirSync } from "node:fs";
import { buildPath } from "./artifacts.mjs";

const dir = mkdtempSync("/tmp/openlepus-media-");
const efi = process.env.OPENLEPUS_RESCUE_FIRMWARE || process.env.OPENLEPUS_EFI;
assert(efi, "Set OPENLEPUS_RESCUE_FIRMWARE to external ARM64 UEFI firmware");
test.after(() => rmSync(dir,{recursive:true,force:true}));
const base = buildPath("direct") + "/";
const factory = readFileSync(base+"factory.olst");
const trialBundle = readFileSync(base+"test-2.olst");
const key = readFileSync(base+"signing.pem");
const MiB = 1048576;

test("independent provisioned EFI has no PE imports and carries its notices", {skip:!efi}, () => {
  const path = buildPath("media-test.efi");
  assert.equal(statSync(path).mode & 0o777, 0o600);
  const image = readFileSync(path);
  const pe = image.readUInt32LE(60);
  assert.equal(image.readUInt32LE(pe), 0x4550);
  assert.equal(image.readUInt16LE(pe + 4), 0xaa64);
  const header = pe + 24;
  assert.equal(image.readUInt16LE(header), 0x20b);
  assert.equal(image.readBigUInt64LE(header + 120), 0n, "no imported library");
  const notices = buildPath("media-test.licenses");
  assert.match(readFileSync(notices + "/NOTICE", "utf8"), /Apache-2.0 is selected/);
  for (const file of ["Apache-2.0.txt", "MoonBit-Core.NOTICE", "GNU-EFI.copyright",
    "Mbed-TLS.LICENSE", "Proton-RSA.moon.mod", "Proton-PKI.moon.mod"]) {
    assert(statSync(notices + "/" + file).size > 0, file);
  }
  assert(!readdirSync(notices, {recursive:true}).some(name => /seed\.h|signing|approval|\.pem$|\.key$/.test(name)),
    "license bundle contains provisioning material");
});

function disk(name, size=145) {
  const path = dir+"/"+name;
  writeFileSync(path,"",{flag:"wx"});
  truncateSync(path,size*MiB);
  return path;
}
function patch(path, offset, data) {
  const fd = openSync(path,"r+");
  try { assert.equal(writeSync(fd,data,0,data.length,offset),data.length); }
  finally { closeSync(fd); }
}
function digest(path, start=0, end=145*MiB) {
  const hash = createHash("sha256");
  const fd = openSync(path,"r");
  const block = Buffer.alloc(MiB);
  try {
    for (let pos=start;pos<end;pos+=MiB) {
      const n = Math.min(MiB,end-pos);
      assert.equal(readSync(fd,block,0,n,pos),n);
      hash.update(block.subarray(0,n));
    }
    return hash.digest("hex");
  } finally { closeSync(fd); }
}
function run(disks, bundle, action, code, interrupt=0) {
  const input = dir+"/request";
  const header = Buffer.alloc(16);
  header.writeUInt32LE(bundle.length);
  header.writeUInt32LE(action,4);
  header.writeUInt32LE(interrupt,8);
  writeFileSync(input,Buffer.concat([header,bundle]));
  const args = ["-machine","virt,acpi=off","-cpu","cortex-a57","-accel","tcg","-m","512",
    "-nodefaults","-display","none","-serial","stdio","-monitor","none","-no-reboot",
    "-bios",efi,"-device","virtio-rng-device",
    "-device","loader,file="+input+",addr=0x48000000,force-raw=on"];
  args.push("-kernel",buildPath("media-test.efi"));
  for (const [i,path] of disks.entries()) {
    args.push("-drive","file="+path+",format=raw,if=none,id=d"+i,
      "-device","virtio-blk-device,drive=d"+i);
  }
  const log = execFileSync("qemu-system-aarch64",args,{encoding:"utf8",timeout:90000});
  assert.match(log,/PROBE PASS/);
  assert.doesNotMatch(log,/Starting kernel|Linux version|panic/);
  assert.equal(Number(log.match(/MEDIA RESULT (\d+)/)?.[1]),code,log);
  return log;
}

function resign(change, privateKey=key) {
  const body = Buffer.from(factory.subarray(256));
  change(body);
  return Buffer.concat([sign("sha256",body,privateKey),body]);
}

test("OLUP authenticates the header and ordered hashes of the exact boot slot", () => {
  const publicKey = readFileSync(base+"provision/update.pub");
  for (const [version, original] of [["factory",factory],["test-2",trialBundle]]) {
    const wire = readFileSync(base+version+".olup");
    const bytes = original.length-256;
    const block = 128*1024;
    const count = Math.ceil(bytes/block);
    const prefix = 768 + count*32;
    assert.equal(wire.length,prefix+bytes);
    const signature = wire.subarray(0,256);
    const manifest = wire.subarray(256,prefix);
    assert.equal(manifest.toString("ascii",0,4),"OLUP");
    assert(manifest.subarray(4,512).equals(original.subarray(260,768)));
    assert(verify("sha256",manifest,publicKey,signature));
    for (const position of [12,96,512,manifest.length-1]) {
      const changed = Buffer.from(manifest);
      changed[position] ^= 1;
      assert(!verify("sha256",changed,publicKey,signature));
    }
    const payload = wire.subarray(prefix);
    assert(payload.equals(original.subarray(256)));
    for (let i=0;i<count;i++) {
      const chunk = payload.subarray(i*block,(i+1)*block);
      const expected = manifest.subarray(512+i*32,544+i*32);
      const digest = data => createHash("sha256").update(data).digest();
      assert(digest(chunk).equals(expected));
      assert(!digest(chunk.subarray(1)).equals(expected));
    }
  }
});

test("portable bundles exclude the per-device archive", () => {
  const seed = readFileSync(base+"provision/device");
  for (const bundle of [factory,trialBundle]) {
    const start = 768 + Math.ceil(bundle.readUInt32LE(260)/512)*512;
    const archive = gunzipSync(bundle.subarray(start));
    for (const file of ["etc/admin.key","etc/admin.crt","etc/device-id",
      "etc/calibration","etc/update.pub","run/wifi/initial"]) {
      assert(seed.includes(file+"\0"),file);
      assert(!archive.includes(file+"\0"),file);
    }
    assert(!seed.includes("etc/admin.users\0"));
    assert(!archive.includes("-----BEGIN PRIVATE KEY-----"));
  }
});

test("firmware rejects unauthorised or malformed media before writing", () => {
  const path = disk("reject");
  const before = digest(path);
  run([path],factory,0,1);
  assert.equal(digest(path),before);
  const other = generateKeyPairSync("rsa",{modulusLength:2048}).privateKey;
  const cases = [
    resign(() => {},other),
    resign(body => body.write("virt-x64",12)),
    resign(body => body.write("OLI0",20)),
    resign(body => body.writeUInt32LE(0xffffffff,4)),
    resign(body => body.writeUInt32LE(32506368,8)),
    resign(body => body[512] ^= 1),
    resign(body => body[body.length-1] ^= 1),
    factory.subarray(0,100),
    factory.subarray(0,-512),
    Buffer.concat([factory,Buffer.alloc(512)]),
  ];
  for (const bundle of cases) {
    run([path],bundle,1,2);
    assert.equal(digest(path),before);
  }
});

test("target must be unique, supported and blank or a matching provisioned board", () => {
  const path = disk("first");
  const second = disk("second");
  const empty = digest(path);
  run([],factory,1,3);
  run([path,second],factory,1,3);
  assert.equal(digest(path),empty);
  assert.equal(digest(second),empty);
  const legacy = disk("legacy",193);
  patch(legacy,450,Buffer.of(0xef));
  const old = digest(legacy,0,193*MiB);
  run([legacy],factory,1,3);
  assert.equal(digest(legacy,0,193*MiB),old);
  patch(path,75*MiB,Buffer.of(1));
  const unknown = digest(path);
  run([path],factory,1,4);
  assert.equal(digest(path),unknown);
  for (const [offset,value] of [[65536,1],[4608,65],[5120,0],[5123,49],[450,239]]) {
    execFileSync("cp",["--sparse=always",base+"factory.img",second]);
    patch(second,offset,Buffer.of(value));
    const before = digest(second);
    run([second],trialBundle,2,4);
    assert.equal(digest(second),before);
  }
});

test("interrupted install retries only identical media and activates last", t => {
  const path = disk("install");
  run([path],factory,1,5,40);
  assert.equal(digest(path,4096,5120),createHash("sha256").update(Buffer.alloc(1024)).digest("hex"));
  const partial = digest(path);
  run([path],trialBundle,1,4);
  assert.equal(digest(path),partial);
  patch(path,144*MiB,Buffer.of(42));
  const changed = digest(path);
  run([path],factory,1,4);
  assert.equal(digest(path),changed);
  patch(path,144*MiB,Buffer.of(0));
  // Interrupt before the marker, partition table and final activation.
  // Retry the very same medium each time and inspect it between boots.
  const blank = createHash("sha256").update(Buffer.alloc(512)).digest("hex");
  for (const part of [5,6,7]) {
    run([path],factory,1,5,part);
    assert.equal(digest(path,49*MiB,49*MiB+factory.length-256),
      digest(base+"factory.olst",256,factory.length));
    assert.equal(digest(path,5120,5632),part>5 ? digest(base+"factory.img",5120,5632) : blank);
    assert.equal(digest(path,0,512),part>6 ? digest(base+"factory.img",0,512) : blank);
    assert.equal(digest(path,4096,5120),createHash("sha256").update(Buffer.alloc(1024)).digest("hex"));
  }
  const log = run([path],factory,1,0);
  t.diagnostic(log.match(/peak bytes \d+/)[0]);
  // The receipt at sector 11 is the only difference from the factory disk.
  for (const [from,to] of [[0,11*512],[12*512,145*MiB]])
    assert.equal(digest(path,from,to),digest(base+"factory.img",from,to));
  const installed = digest(path);
  run([path],factory,1,4);
  assert.equal(digest(path),installed);
});

for (const active of ["A","B"]) test("repair protects identity, settings and confirmed "+active, () => {
  const path = disk("repair"+active);
  execFileSync("cp",["--sparse=always",base+"factory.img",path]);
  const next = active==="A" ? "B" : "A";
  const start = (active==="A" ? 97 : 49)*MiB;
  patch(path,4096,Buffer.from(active+"OK!"));
  if (active==="B") patch(path,97*MiB,factory.subarray(256));
  patch(path,48*MiB,Buffer.from("retained"));
  const protectedData = () => [[0,4608],[5120,start],[start+trialBundle.length-256,145*MiB]]
    .map(([from,to]) => digest(path,from,to));
  const before = protectedData();
  run([path],trialBundle,2,5,40);
  assert.deepEqual(protectedData(),before);
  assert.equal(digest(path,4608,5120),digest(base+"factory.img",4608,5120));
  // Stop after the inactive payload has been flushed but before its trial tag.
  run([path],trialBundle,2,5,next==="A" ? 7 : 8);
  assert.deepEqual(protectedData(),before);
  assert.equal(digest(path,start,start+trialBundle.length-256),digest(base+"test-2.olst",256,trialBundle.length));
  assert.equal(digest(path,4608,5120),digest(base+"factory.img",4608,5120));
  run([path],trialBundle,2,0);
  assert.deepEqual(protectedData(),before);
  assert.equal(digest(path,start,start+trialBundle.length-256),digest(base+"test-2.olst",256,trialBundle.length));
  assert.equal(digest(path,4608,5120),createHash("sha256").update(next+"OK!").update(Buffer.alloc(508)).digest("hex"));
  const pending = digest(path);
  run([path],factory,2,4);
  assert.equal(digest(path),pending);
});
