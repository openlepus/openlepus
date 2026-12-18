import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import test from "node:test";
import { tcpSummary } from "./tcp-summary.mjs";
import { captureHttps } from "./https-packets.mjs";

test("packet diagnostics stay optional and bound to the disposable LAN", async t => {
  const dir = await mkdtemp("/tmp/openlepus-capture-");
  t.after(() => rm(dir, {recursive:true, force:true}));
  const args = [];
  assert.equal(captureHttps(args, dir, 1234, undefined), undefined);
  assert.deepEqual(args, []);
  assert.throws(() => captureHttps(args, dir, 0, "both"));
  assert.throws(() => captureHttps(args, dir, 443, "arbitrary"));
  const finish = captureHttps(args, dir, 1234, "guest");
  assert.deepEqual(args, ["-object", "filter-dump,id=first,netdev=lan,maxlen=96,file=" + dir + "/first.pcap"]);
  assert.equal(await finish(false), undefined);
  assert.equal(await finish(true), undefined);
});

const host = "127.0.0.1.46464", user = "127.0.0.1.51991";
const router = "10.42.0.1.443", peer = "10.42.0.2.49341";
const frame = (time, from, to, flags, bytes = 0) =>
  `1790000001.${time} IP ${from} > ${to}: Flags [${flags}], seq 401533843, win 8192, length ${bytes}\n`;

test("summarize only the first forwarded flow, including a server FIN before reset", () => {
  const input = frame("421100", host, user, "R") +
    frame("422000", user, host, "S").replace("win 8192", "win 8192, options [mss 1460,sackOK]") +
    frame("422700", host, user, "S.") +
    frame("423000", "127.0.0.1.51992", host, "S") +
    frame("424000", host, "127.0.0.1.51992", "R.") +
    frame("425000", user, host, "P.", 155) +
    frame("501000", host, user, "F.") +
    frame("502000", user, host, "R") +
    frame("504000", user, host, "S");
  assert.equal(tcpSummary(input, 46464),
    "first-close=s>c:F@79ms observed-bytes(c>s/s>c)=155/0 0:c>s:S/0 1:s>c:S./0 3:c>s:P./155 79:s>c:F./0 80:c>s:R/0");
});

test("ignore unrelated endpoints, malformed lines, fragments and private data", () => {
  const invalid = frame("100000", user, router, "S") +
    frame("100000", peer, "10.42.0.3.443", "S") +
    frame("100000", "10.42.0.300.1234", router, "S") +
    frame("100000", peer, router, "S.").replace("length 0", "[|tcp]") +
    "tcpdump: private text\nAuthorization: Basic secret\n" + frame("100000", router, peer, "F.");
  assert.equal(tcpSummary(invalid, 443), "no-syn");
  const syn = frame("200000", peer, router, "S");
  assert.equal(tcpSummary(syn + invalid + frame("204000", peer, router, "R."), 443),
    "first-close=c>s:R@4ms observed-bytes(c>s/s>c)=0/0 0:c>s:S/0 4:c>s:R./0");
  assert.equal(tcpSummary(syn, 443), "first-close=none observed-bytes(c>s/s>c)=0/0 0:c>s:S/0");
});

test("bound packet output without losing the first close", () => {
  const input = frame("100000", peer, router, "S") +
    frame("100100", router, peer, ".", 1).repeat(500) + frame("202000", router, peer, "R.");
  const summary = tcpSummary(input, 443);
  assert.match(summary, /^first-close=s>c:R@102ms .* \.\.\.$/);
  assert(summary.includes("observed-bytes(c>s/s>c)=0/500"));
  assert(summary.length < 800);
});
