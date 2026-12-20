import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import test from "node:test";
import { httpsRoles, httpsTrace } from "./https-trace.mjs";

const access = "OLHTTPS stage=complete status=200";

test("unmodified device images do not expect a proxy trace", () => {
  const trace = httpsTrace({proxyExpected:false});
  trace.serial(access);
  assert.match(trace.report("ok"), /proxy=off /);
  assert(!trace.proxy);
});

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

test("track the listener lifetime independently of manager and owner", () => {
  const trace = httpsTrace();
  trace.serial("init: started pid=11");
  trace.serial("/router httpd pid=12");
  trace.serial("init: reaped pid=12 status=137");
  trace.serial("/router httpd pid=13");
  assert.match(trace.report("close"), /:manager=11 .*:proxy=12 .*:proxy-exit=137 .*:proxy=13$/);
});

test("MoonTLS reports only ordered first-request stages and completes after the body", async () => {
  const trace = httpsTrace();
  const emit = stage => trace.serial("OLHTTPS stage=" + stage);
  trace.serial("https ready");
  for (const stage of ["accept", "tls", "request", "upstream", "response status=200"]) emit(stage);
  for (const stage of ["tls", "response status=404", "complete", "complete status=200 extra",
    "complete status=999", "complete status=200\nAuthorization: Basic user"]) emit(stage);
  assert(!trace.proxy);
  const pending = trace.drain();
  emit("complete status=200");
  await pending;
  emit("complete status=500");
  assert(trace.proxy);
  const report = trace.report("ok");
  assert.match(report, /:https-ready .*stage=accept .*stage=tls .*stage=request .*stage=upstream .*stage=response status=200 .*stage=complete status=200$/);
  assert.equal(report.match(/OLHTTPS/g).length, 6);
  assert.doesNotMatch(report, /Authorization|extra|status=(404|500|999)/);
});

test("wired startup requires a single manager and a distinct ready HTTPS process", () => {
  function check(lines) {
    const roles = httpsRoles();
    lines.forEach(roles.observe);
    roles.verify({diagnostic() {}});
  }
  const manager = "init: started pid=12", worker = "/router httpd pid=18", ready = "https ready";
  check([manager, worker, ready]);
  check([worker, ready, manager]);
  for (const lines of [
    [worker, ready], [manager, ready], [manager, worker],
    [manager, worker, ready, "init: started pid=13"],
    [manager, worker, ready, "/router httpd pid=19"],
    [manager, worker, ready, ready],
    [manager, "/router httpd pid=12", ready],
    [manager, "/router https pid=18", ready],
    [manager, worker + " extra", ready],
  ]) assert.throws(() => check(lines));
});

test("embedded wired startup requires the named HTTPS worker", () => {
  const roles = httpsRoles({embedded:true});
  ["init: started pid=12", "/router httpd pid=19", "/sbin/httpd httpd pid=18", "https ready"].forEach(roles.observe);
  roles.verify({diagnostic() {}});
  const wrong = httpsRoles({embedded:true});
  ["init: started pid=12", "/router httpd pid=18", "https ready"].forEach(wrong.observe);
  assert.throws(() => wrong.verify({diagnostic() {}}));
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
