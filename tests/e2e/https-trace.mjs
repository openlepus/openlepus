import assert from "node:assert/strict";
import {errorMonitor} from "node:events";
import core from "./host/_build/js/debug/build/shared/shared.js";

export function httpsRoles({embedded = false} = {}) {
  const roles = core.new_roles(embedded);
  return {
    observe(line) { core.role_line(roles, line); },
    verify(t) {
      const report = core.role_report(roles);
      assert(report, "expected one manager and one distinct ready HTTPS worker");
      t.diagnostic(report);
    },
  };
}

// Error fields can be non-enumerable. Never serialize the request or socket.
function reason(error) {
  if (typeof error === "string") return error;
  return {code:error?.code, message:error?.message, syscall:error?.syscall};
}

export function httpsTrace({proxyExpected = true} = {}) {
  const trace = core.new_https(proxyExpected);
  const start = performance.now();
  const elapsed = () => Math.round(performance.now() - start);
  const receipt = Promise.withResolvers();
  const proxy = () => Boolean(core.proxy(trace));
  function serial(line) {
    if (typeof line !== "string") return;
    core.serial(trace, line, elapsed);
    if (proxy()) receipt.resolve();
  }

  function request(req) {
    if (!core.attach(trace, elapsed())) return;
    let socket;
    function record(event, value) {
      core.client_event(trace, elapsed(), event,
        JSON.stringify([value, socket?.bytesRead, socket?.bytesWritten]));
    }
    // Only monitor errors. The request owner consumes the response and errors.
    function watch(stream, name) {
      stream.once(errorMonitor, err => record(name + "-error", reason(err)));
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
      socket.once("secureConnect", () => record("secureConnect", socket.getProtocol()));
      socket.prependOnceListener("end", () => record("EOF"));
    });
    req.prependOnceListener("response", res => {
      record("response", res.statusCode);
      watch(res, "res");
      res.once("aborted", () => record("aborted", res.complete));
      res.once("end", () => record("end", res.complete));
    });
  }

  function report(outcome) {
    return core.report_json(trace, JSON.stringify(reason(outcome)),
      process.versions.node, process.versions.openssl);
  }
  async function drain() {
    if (!proxyExpected || proxy()) return;
    const timer = setTimeout(receipt.resolve, 250);
    try { await receipt.promise; }
    finally { clearTimeout(timer); }
  }
  return {serial, request, report, drain, proxyExpected, get proxy() { return proxy(); }};
}
