import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import test from "node:test";
import { httpsTrace } from "./https-trace.mjs";

test("unmodified device images do not expect an nginx trace", () => {
  const trace = httpsTrace({proxyExpected:false});
  assert.match(trace.report("ok"), /proxy=off /);
});

const access = "OLHTTPS pid=12 conn=1 status=200 sent=12568 body=12345 upstream=200 upstream_bytes=12345 time=0.024 done=OK";

test("a failed request can collect one late proxy record before teardown", async () => {
  const trace = httpsTrace();
  const pending = trace.drain();
  assert(!trace.proxy);
  trace.serial(access);
  await pending;
  assert(trace.report("close").includes(access));
  const silent = httpsTrace();
  await silent.drain();
  assert.equal(silent.proxy, false);
  assert.match(silent.report("cancelled"), /^HTTPS cancelled /);
});

test("guest and client observations share a clock and distinguish TLS from a response", t => {
  let now = 100;
  t.mock.method(performance, "now", () => now++);
  const trace = httpsTrace();
  ["init: ready pid=1", "init: owner pid=10", "init: started pid=11",
    "OpenLepus OS  http://127.0.0.1:8787/", "startup https",
    "routing ready wan=eth1 lan=eth0"].forEach(trace.serial);
  const req = new EventEmitter();
  const socket = Object.assign(new EventEmitter(), {getProtocol:() => "TLSv1.3", bytesRead:0, bytesWritten:134});
  trace.request(req);
  req.emit("socket", socket);
  socket.emit("connect");
  socket.emit("secureConnect");
  req.emit("finish");
  const reset = Object.assign(new Error("socket hang up"), {code:"ECONNRESET"});
  socket.on("end", () => req.emit("error", reset));
  assert.throws(() => socket.emit("end"), err => err === reset);
  assert.equal(trace.proxy, false);
  const first = trace.report(reset);
  assert.match(first, /^HTTPS ECONNRESET\/hangup node=\d+\.\d+\.\d+ openssl=\d+\.\d+\.\d+ /);
  assert(first.endsWith("1:pid1 2:owner=10 3:manager=11 4:http-listener 5:https 6:routing " +
    "7:request 8:socket 9:connect 10:secureConnect=TLSv1.3 11:finish 12:EOF 13:req-error=ECONNRESET/hangup"));
  // Serial and close events may arrive after rejection but before teardown.
  trace.serial(access);
  trace.serial("init: reaped pid=20 status=143");
  trace.serial("init: reaped pid=11 status=137");
  trace.serial("init: started pid=22");
  socket.emit("close", false);
  req.emit("close");
  assert(trace.proxy);
  const report = trace.report(reset);
  assert(report.includes("proxy=true bytesRead=0 bytesWritten=134"));
  assert(report.endsWith("14:" + access + " 15:manager-exit=137 16:manager=22 17:socket-close 18:req-close"));
  assert.doesNotMatch(report, /response=|143/);
});

test("separate complete, truncated and aborted responses without consuming data or errors", () => {
  for (const outcome of ["complete", "incomplete", "aborted"]) {
    const trace = httpsTrace();
    const req = new EventEmitter();
    const res = Object.assign(new EventEmitter(), {statusCode:200, complete:outcome === "complete"});
    trace.request(req);
    req.emit("response", res);
    assert.equal(res.listenerCount("data"), 0);
    if (outcome === "aborted") {
      res.emit("aborted");
      const err = Object.assign(new Error(), {code:"ECONNRESET", syscall:"read"});
      assert.throws(() => res.emit("error", err), e => e === err);
    } else res.emit("end");
    res.emit("close");
    const report = trace.report(outcome);
    assert.match(report, /response=200 .*:res-close$/);
    if (outcome === "aborted") assert.match(report, /aborted complete=false .*res-error=ECONNRESET\/read/);
    else assert(report.includes("end complete=" + res.complete));
  }
});

test("only the first strict proxy record is admitted", () => {
  for (const done of ["", "-", "OK"]) {
    const trace = httpsTrace();
    for (const line of [access + " extra", access + "\n", "prefix " + access, access.replace("conn=1", "conn=2"),
      access.replace("pid=12", "pid=unknown"), access.replace("0.024", "123"), access.replace("OK", "ok")]) {
      trace.serial(line);
    }
    assert(!trace.proxy);
    const line = access.replace("upstream=200 upstream_bytes=12345", "upstream=- upstream_bytes=-").replace("OK", done);
    trace.serial(line);
    trace.serial(access);
    assert(trace.proxy);
    assert(trace.report("status").endsWith(line));
  }
});

test("bounded output rejects arbitrary fields, ignores later requests and keeps the first error", () => {
  const trace = httpsTrace();
  const secret = "secret\nAuthorization: Basic user";
  trace.serial(secret);
  trace.serial("init: started pid=11 " + secret);
  trace.serial("OpenLepus OS  http://127.0.0.1:8787/" + secret);
  trace.serial(access + secret);
  for (let i = 0; i < 1000; ++i) trace.serial("init: started pid=11");
  trace.serial(access);
  const req = Object.assign(new EventEmitter(), {path:secret, headers:{authorization:secret}});
  const socket = Object.assign(new EventEmitter(), {getProtocol:() => secret, bytesRead:secret, bytesWritten:-1});
  trace.request(req);
  req.emit("socket", socket);
  socket.emit("secureConnect");
  const err = Object.assign(new Error(secret), {code:"ERR_SSL_TLSV1_ALERT_INTERNAL_ERROR", syscall:secret});
  assert.throws(() => socket.emit("error", err), e => e === err);
  const later = new EventEmitter();
  trace.request(later);
  assert.deepEqual(later.eventNames(), []);
  const report = trace.report({code:secret, message:secret});
  assert(report.length < 1024);
  assert.doesNotMatch(report, /secret|Authorization|https?:|[\r\n]/);
  assert.match(report, /serial-limit .*OLHTTPS .*secureConnect=\? .*socket-error=ERR_SSL_TLSV1_ALERT_INTERNAL_ERROR$/);
});
