import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import test from "node:test";
import { slotTrace, testLogLevel, traceSteps } from "./trace-steps.mjs";

function restoreLogLevelAfter(t) {
  const initial = process.env.OPENLEPUS_TEST_LOG;
  t.after(() => {
    if (initial === undefined) delete process.env.OPENLEPUS_TEST_LOG;
    else process.env.OPENLEPUS_TEST_LOG = initial;
  });
}

test("only the selected detail is printed, with the same result and error", async t => {
  restoreLogLevelAfter(t);
  delete process.env.OPENLEPUS_TEST_LOG;
  assert.equal(testLogLevel(), "error");
  assert.throws(() => testLogLevel("verbose"), /OPENLEPUS_TEST_LOG/);
  for (const level of ["off","error","info","debug"]) {
    process.env.OPENLEPUS_TEST_LOG = level;
    const logs = [];
    const abort = new AbortController();
    const ctx = {signal:abort.signal, diagnostic:s => logs.push(s)};
    const run = fn => traceSteps(ctx, "firmware", fn);
    assert.equal(await traceSteps(ctx, "private", () => 42), 42);
    assert.deepEqual(logs, []);
    assert.equal(await run(mark => { mark("update-http", 202); return 42; }), 42);
    assert.equal(logs.length, Number(level === "info" || level === "debug"));
    assert.equal(logs.join("").includes("update-http=202"), level === "debug");
    logs.length = 0;
    const failure = new Error("private detail");
    await assert.rejects(run(mark => {
      mark("Authorization: private");
      mark(["private"]);
      mark("update-http", 0, 1, 2, 3);
      for (let n = 0; n < 50; n++) mark("update-http", n);
      mark("write-start", "private");
      throw failure;
    }), e => e === failure);
    assert.equal(logs.length, Number(level !== "off"));
    if (logs.length) {
      assert.match(logs[0], /failed .*dropped=27 .*update-http=49 .*write-start=\?/);
      assert.doesNotMatch(logs[0], /private|Authorization|update-http=0\b/);
    }
    logs.length = 0;
    await assert.rejects(run(mark => {
      mark("trial-expired");
      abort.abort();
      throw failure;
    }), e => e === failure);
    assert.equal(logs.length, Number(level !== "off"));
    if (logs.length) assert.match(logs[0], /cancelled .*trial-expired/);
  }
});

test("a complete upload keeps the device and browser milestones in the failure trace", async t => {
  restoreLogLevelAfter(t);
  process.env.OPENLEPUS_TEST_LOG = "error";
  const logs = [];
  const failure = new Error("timeout");
  await assert.rejects(traceSteps({signal:t.signal, diagnostic:s => logs.push(s)}, "firmware", mark => {
    const trace = slotTrace(mark);
    const page = new EventEmitter(), socket = new EventEmitter();
    trace.observePage(page);
    page.emit("websocket", socket);
    const update = {url:() => "https://private.invalid/api/v1/update", status:() => 202};
    page.emit("request", update);
    trace.onLine("private");
    trace.onLine("update: first block durable");
    for (let percent = 0; percent <= 100; percent += 5) {
      const payload = JSON.stringify({type:"progress", stage:["Writing",{percent}]});
      socket.emit("framereceived", {payload});
    }
    page.emit("response", update);
    trace.onLine("OpenLepus EFI: start slot A trial=1");
    throw failure;
  }), error => error === failure);
  assert.equal(logs.length, 1);
  assert.match(logs[0], /update-request .*first-block-durable .*write-frame=100 .*update-http=202 .*slot-a/);
  assert.doesNotMatch(logs[0], /private/);
});
