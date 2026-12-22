// Offline only. The serial source and the wired client's leaf capture must
// be independent. Never include paths, IDs or certificates in the report.
import { X509Certificate } from "node:crypto";
import { closeSync, constants, fstatSync, lstatSync, openSync, readSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { checkColdTrace, traceLimit } from "./bpi-r3-trace.mjs";

export function checkWiredCertificate([, id, pin], cert) {
  if (!cert || cert.fingerprint256.replaceAll(":", "").toLowerCase() !== pin ||
      cert.subject !== "CN=OpenLepus Wired " + id || !cert.checkIP("10.42.0.1") ||
      Date.parse(cert.validFrom) !== Date.UTC(2020, 0, 1) ||
      Date.parse(cert.validTo) !== Date.UTC(2040, 0, 1) ||
      cert.subject !== cert.issuer || !cert.verify(cert.publicKey)) {
    throw new Error("wired certificate mismatch");
  }
}

function capture(path, limit) {
  if (!lstatSync(path).isFile()) throw new Error("expected regular file");
  const fd = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  try {
    const stat = fstatSync(fd);
    const size = stat.size;
    if (!stat.isFile() || size < 1 || size > limit) throw new Error("invalid capture");
    const data = Buffer.alloc(size + 1);
    if (readSync(fd, data) !== size) throw new Error("incomplete capture");
    return data.subarray(0, size);
  } finally {
    closeSync(fd);
  }
}

function observation(profile, log, leaf) {
  const data = capture(log, traceLimit);
  const identity = checkColdTrace(profile, data, {local:true});
  const pem = capture(leaf, 16384);
  const cert = new X509Certificate(pem);
  if (pem.toString("latin1").replaceAll("\r\n", "\n").trim() !== cert.toString().trim()) {
    throw new Error("expected one PEM certificate");
  }
  checkWiredCertificate(identity, cert);
  return {data, cert};
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  try {
    const [profile, logA, leafA, logB, leafB, ...extra] = process.argv.slice(2);
    if (!leafB || extra.length) throw new Error("invalid arguments");
    const first = observation(profile, logA, leafA);
    const second = observation(profile, logB, leafB);
    if (first.data.equals(second.data) || !first.cert.raw.equals(second.cert.raw)) {
      throw new Error("duplicate capture or changed identity");
    }
    console.log("Both TF traces match the same wired certificate");
  } catch {
    console.error("Cannot verify the TF traces and wired certificates");
    process.exitCode = 1;
  }
}
