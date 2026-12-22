import assert from "node:assert/strict";
import { mkdtemp, readFile, readdir, rm } from "node:fs/promises";
import { readNewc } from "./image-busybox-audit.mjs";
import { get } from "node:https";
import { connect, checkServerIdentity } from "node:tls";
import { once } from "node:events";
import test from "node:test";
import { buildPath } from "./artifacts.mjs";
import { bootR3 } from "./bpi-r3.mjs";
import { loopbackPort } from "./loopback.mjs";

async function cold(t, dir) {
  const port = await loopbackPort();
  const router = await bootR3(t, dir, {port});
  try {
    const [, id, pin] = router.identity;
    // Obtain the public certificate without sending an HTTP request.
    // Only the fingerprint from the independent console can authorize it.
    const socket = connect({host:"127.0.0.1", port, rejectUnauthorized:false,
      signal:AbortSignal.timeout(15000)});
    let cert;
    try {
      await once(socket, "secureConnect");
      cert = socket.getPeerX509Certificate();
      assert.equal(cert.fingerprint256.replaceAll(":", "").toLowerCase(), pin);
      assert.equal(cert.subject, "CN=OpenLepus Wired " + id);
      assert(cert.verify(cert.publicKey));
    } finally {
      socket.destroy();
    }
    const response = await new Promise((resolve, reject) => {
      const req = get({host:"127.0.0.1", port, agent:false, ca:cert.toString(),
        checkServerIdentity:(_, leaf) => checkServerIdentity("10.42.0.1", leaf),
        signal:AbortSignal.timeout(15000)}, resolve);
      req.on("error", reject);
    });
    assert.equal(response.socket.getPeerX509Certificate().fingerprint256, cert.fingerprint256);
    assert.equal(response.statusCode, 200);
    assert.equal(response.headers["www-authenticate"], undefined);
    let body = "";
    for await (const chunk of response) body += chunk;
    assert.match(body, /OpenLepus/);
    return {id, pin, publicKey:cert.publicKey.export({format:"der", type:"spki"})};
  } finally {
    await router.stop();
  }
}

test("fresh TF cards initialize independently and retain their offline HTTPS identity", {timeout:300000}, async t => {
  assert.equal(process.env.OPENLEPUS_BPI_R3_TARGET, "tf-local");
  assert.deepEqual(await readdir(buildPath("device-tf-local")), ["boot.cpio"]);
  const archive = await readFile(buildPath("device-tf-local/boot.cpio"));
  const files = readNewc(archive);
  for (const [name, entry] of files) {
    assert(!/setup\.html|admin\.users|serial-rescue/.test(name));
    assert(!entry.data.toString("ascii", 0, 80).includes("-----BEGIN "));
  }
  for (const suffix of ["crt", "key"]) {
    const entry = files.get("/etc/admin." + suffix);
    assert.equal(entry.mode & 0o170000, 0o120000);
    assert.equal(entry.data.toString().replace(/\0$/, ""), "/run/device/server." + suffix);
  }
  const a = await mkdtemp("/tmp/openlepus-id-");
  t.after(() => rm(a, {recursive:true, force:true}));
  const b = await mkdtemp("/tmp/openlepus-id-");
  t.after(() => rm(b, {recursive:true, force:true}));
  const first = await cold(t, a);
  assert.deepEqual(await cold(t, a), first);
  const other = await cold(t, b);
  assert.notEqual(first.id, other.id);
  assert.notEqual(first.pin, other.pin);
  assert(!first.publicKey.equals(other.publicKey));
});
