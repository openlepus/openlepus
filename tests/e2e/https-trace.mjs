import assert from "node:assert/strict";
import { errorMonitor } from "node:events";

const listener = /^\/(?:router|sbin\/httpd) httpd pid=([1-9]\d{0,6})$/;
const proxyStage = /^OLHTTPS stage=(?:(accept|tls|request|upstream)|(response|complete) status=[1-5]\d{2})$/;
const stages = ["accept", "tls", "request", "upstream", "response", "complete"];
const codes = new Set([
  "ECONNRESET", "ECONNREFUSED", "EPIPE", "ETIMEDOUT", "ECONNABORTED",
  "ERR_SSL_TLSV1_ALERT_INTERNAL_ERROR", "ERR_SSL_SSLV3_ALERT_HANDSHAKE_FAILURE",
  "ERR_SSL_UNEXPECTED_EOF_WHILE_READING", "ERR_TLS_CERT_ALTNAME_INVALID",
  "ERR_STREAM_PREMATURE_CLOSE", "HPE_INVALID_EOF_STATE", "CERT_HAS_EXPIRED", "ERR_ASSERTION",
]);

function failure(err) {
  if (["ok", "cancelled", "timeout", "aborted", "incomplete", "status", "close"].includes(err)) return err;
  const {code, message, syscall} = err ?? {};
  if (message === "admin timeout") return "timeout";
  if (message === "incomplete response") return "incomplete";
  if (!codes.has(code)) return "unknown";
  if (message === "socket hang up") return code + "/hangup";
  return ["connect", "read", "write"].includes(syscall) ? code + "/" + syscall : code;
}

function count(n) {
  return Number.isSafeInteger(n) && n >= 0 ? n : "?";
}

// Observe the ordinary wired image without opening a probe connection or
// delaying the first GET. The manager and HTTPS worker have separate PIDs.
export function httpsRoles({embedded = false} = {}) {
  let manager, https, launches = 0, workers = 0, ready = 0;
  function observe(line) {
    const started = /^init: started pid=([1-9]\d{0,6})$/.exec(line);
    const worker = listener.exec(line);
    if (started) {
      manager = Number(started[1]);
      launches++;
    } else if (worker && line.startsWith(embedded ? "/sbin/httpd " : "/router ")) {
      https = Number(worker[1]);
      workers++;
    } else if (line === "https ready") {
      ready++;
    }
  }
  function verify(t) {
    assert.equal(launches, 1, "expected one manager launch before the first response");
    assert.equal(workers, 1, "expected one HTTPS worker launch before the first response");
    assert.equal(ready, 1, "expected one HTTPS readiness message");
    assert(manager > 1 && https > 1 && manager !== https, "expected distinct manager and HTTPS processes");
    t.diagnostic("manager pid=" + manager + " httpd pid=" + https);
  }
  return {observe, verify};
}

// Times are host observations in one monotonic clock. A socket EOF does not
// identify which endpoint closed the connection, or imply a TCP reset.
export function httpsTrace({proxyExpected = true} = {}) {
  const start = performance.now();
  const events = [];
  const receipt = Promise.withResolvers();
  const pids = new Map();
  let lastStage = -1;
  let proxy = false, attached = false, serialCount = 0;
  let read = "?", written = "?";
  function mark(event) {
    events.push(Math.round(performance.now() - start) + ":" + event);
  }

  function serial(line) {
    if (typeof line !== "string" || line.length > 180) return;
    const match = proxyExpected && !proxy && proxyStage.exec(line);
    if (match) {
      const stage = match[1] ?? match[2];
      const index = stages.indexOf(stage);
      if (index <= lastStage) return;
      lastStage = index;
      mark(line);
      if (stage === "complete") {
        proxy = true;
        receipt.resolve();
      }
      return;
    }
    // Bound guest noise separately so it can never evict the client or proxy.
    if (serialCount >= 16) return;
    let event;
    if (line === "init: ready pid=1") {
      pids.clear();
      event = "pid1";
    }
    else if (line === "init: reboot" || line === "init: poweroff") event = line.slice(6);
    else if (line === "OpenLepus OS  http://127.0.0.1:8787/") event = "http-listener";
    else if (line === "https ready") event = "https-ready";
    else if (line === "startup https") event = "https";
    else if (/^routing ready wan=eth\d{1,2} lan=eth\d{1,2}$/.test(line)) event = "routing";
    else {
      const launched = /^init: (started|owner) pid=([1-9]\d{0,6})$/.exec(line);
      const worker = listener.exec(line);
      const exit = /^init: reaped pid=([1-9]\d{0,6}) status=(\d{1,3})$/.exec(line);
      if (worker) {
        pids.set(worker[1], "proxy");
        event = "proxy=" + worker[1];
      } else if (launched) {
        const role = launched[1] === "started" ? "manager" : "owner";
        pids.set(launched[2], role);
        event = role + "=" + launched[2];
      } else if (exit && pids.has(exit[1])) {
        event = pids.get(exit[1]) + "-exit=" + exit[2];
        pids.delete(exit[1]);
      } else return;
    }
    mark(event);
    if (++serialCount === 16) mark("serial-limit");
  }

  function request(req) {
    if (attached) return;
    attached = true;
    mark("request");
    let socket;
    function record(event) {
      read = count(socket?.bytesRead);
      written = count(socket?.bytesWritten);
      mark(event);
    }
    // Observe errors without registering an error handler. The caller owns
    // response consumption, timeouts, rejection and cleanup.
    function watch(stream, name) {
      stream.once(errorMonitor, err => record(name + "-error=" + failure(err)));
      stream.once("close", failed => record(name + (failed ? "-close-error" : "-close")));
    }
    watch(req, "req");
    req.once("finish", () => record("finish"));
    req.once("timeout", () => record("timeout"));
    req.once("socket", connection => {
      socket = connection;
      record("socket");
      watch(socket, "socket");
      socket.once("connect", () => record("connect"));
      socket.once("secureConnect", () => {
        const protocol = socket.getProtocol();
        record("secureConnect=" + (["TLSv1.2", "TLSv1.3"].includes(protocol) ? protocol : "?"));
      });
      socket.prependOnceListener("end", () => record("EOF"));
    });
    req.prependOnceListener("response", res => {
      record("response=" + count(res.statusCode));
      watch(res, "res");
      res.once("aborted", () => record("aborted complete=" + (res.complete === true)));
      res.once("end", () => record("end complete=" + (res.complete === true)));
    });
  }

  function report(reason) {
    const [node, openssl] = [process.versions.node, process.versions.openssl].map(
      value => value.match(/^\d{1,3}\.\d{1,3}\.\d{1,3}/)?.[0] ?? "unknown");
    return `HTTPS ${failure(reason)} node=${node} openssl=${openssl} proxy=${proxyExpected ? proxy : "off"} ` +
      `bytesRead=${read} bytesWritten=${written} ms ${events.join(" ")}`;
  }
  // Collect a delayed record after a failure or a standalone probe.
  // The HTTP result and request deadline are already final.
  async function drain() {
    if (!proxyExpected || proxy) return;
    const timer = setTimeout(receipt.resolve, 250);
    try {
      await receipt.promise;
    } finally {
      clearTimeout(timer);
    }
  }
  return {serial, request, report, drain, proxyExpected, get proxy() { return proxy; }};
}
