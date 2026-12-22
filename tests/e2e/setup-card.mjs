import assert from "node:assert/strict";
import { X509Certificate } from "node:crypto";
import { readFileSync } from "node:fs";
import { buildPath } from "./artifacts.mjs";

// Read only what the owner receives offline. Never include the handout
// or its fields in test diagnostics, even if the markup is incomplete.
export function setupCard(identity) {
  const html = readFileSync(buildPath(identity, "setup.html"), "utf8");
  function field(id) {
    const match = html.match(new RegExp('id="' + id + '"[^>]*>([^<]+)<'));
    assert(match, "missing setup field " + id);
    return match[1];
  }
  assert(!/id="(username|password)"/.test(html));
  return {
    device: field("device"),
    fingerprint: field("fingerprint"),
    lan: field("lan"),
    loopback: field("loopback"),
  };
}

// Keep the TLS identity unique to this device.
export function checkDeviceIdentity(identity, device, ...shared) {
  const card = setupCard(identity);
  const load = name => readFileSync(buildPath(identity, name));
  const certificate = new X509Certificate(load("server.crt"));
  assert(certificate.subject === "CN=" + card.device && certificate.fingerprint256 === card.fingerprint);
  assert(!device.includes("etc/admin.users\0"));
  for (const file of ["server.crt", "server.key"]) {
    const bytes = load(file);
    assert(device.includes(bytes), "missing device " + file);
    assert(shared.every(image => !image.includes(bytes)), "unexpected shared " + file);
  }
  for (const image of [device, ...shared]) {
    assert(!image.includes(card.fingerprint), "setup card in image");
  }
  return card;
}
