// Only the test runner imports this module. Never enable raw serial logging.
export function testLogLevel(value = process.env.OPENLEPUS_TEST_LOG) {
  if (value === undefined) return "error";
  if (["off", "error", "info", "debug"].includes(value)) return value;
  throw new Error("OPENLEPUS_TEST_LOG must be off, error, info or debug");
}

// Callers own the assertions and deadlines. A diagnostic cannot turn an
// observed failure into a successful run, or replace the original error.
export function testLog(t, level, outcome, summary, detail) {
  if (level === "off" || (outcome === "ok" && level === "error")) return;
  t.diagnostic(outcome === "ok" && level === "info" ? summary : detail());
}

export async function traceSteps(t, area, run) {
  const level = testLogLevel();
  if (level === "off" || !["firmware", "rescue", "services"].includes(area)) return run(() => {});
  const start = performance.now();
  const elapsed = () => Math.round(performance.now() - start);
  const events = [];
  let dropped = 0, finished = false;
  function mark(label, ...values) {
    if (finished || typeof label !== "string" || !/^[a-z][a-z0-9-]{0,39}$/.test(label) || values.length > 3) return;
    const data = values.map(n => Number.isSafeInteger(n) && n >= 0 ? n : "?");
    if (events.length === 24) {
      events.shift();
      dropped++;
    }
    events.push(elapsed() + ":" + label + (data.length ? "=" + data.join(",") : ""));
  }
  function report(outcome) {
    if (finished) return;
    finished = true;
    const summary = area + " " + outcome + " " + elapsed() + "ms";
    testLog(t, level, outcome, summary, () =>
      summary + " dropped=" + dropped + " ms " + events.join(" "));
  }
  const cancelled = () => report("cancelled");
  t.signal.addEventListener("abort", cancelled, {once:true});
  try {
    const result = await run(mark);
    report("ok");
    return result;
  } catch (error) {
    report("failed");
    throw error;
  } finally {
    t.signal.removeEventListener("abort", cancelled);
  }
}

// HTTP delivery, a device frame and the next selected slot are independent.
export function slotTrace(mark) {
  let lastStage;
  return {
    onLine(line) {
      const slot = line.match(/^OpenLepus EFI: (?:selected|start) slot ([ABR])/);
      if (slot) mark({A:"slot-a", B:"slot-b", R:"slot-r"}[slot[1]]);
      if (line === "update: writing inactive slot") mark("write-start");
      if (line === "update: first block durable") mark("first-block-durable");
      if (line === "init: unconfirmed trial expired") mark("trial-expired");
      if (line.startsWith("reboot: Restarting")) mark("reboot");
      if (line === "lwIP assertion") mark("lwip-assertion");
      if (line === "SNP TX timeout") mark("snp-tx-timeout");
      if (line === "OpenLepus Rescue: fatal error") mark("rescue-fatal");
    },
    observePage(page) {
      page.on("request", request => {
        if (request.url().endsWith("/api/v1/update")) mark("update-request");
      });
      page.on("requestfailed", request => {
        if (request.url().endsWith("/api/v1/update")) mark("update-failed");
      });
      page.on("response", response => {
        if (response.url().endsWith("/api/v1/update")) mark("update-http", response.status());
        if (response.url().endsWith("/api/v1/restart")) mark("restart-http", response.status());
      });
      page.on("websocket", socket => {
        socket.on("close", () => mark("ws-closed"));
        socket.on("socketerror", () => mark("ws-error"));
        socket.on("framereceived", ({payload}) => {
          const frame = JSON.parse(payload);
          const stage = frame.type === "progress" ? frame.stage : frame.data?.["system.maintenance"];
          const value = frame.type === "unavailable" ? "Unavailable" :
            Array.isArray(stage) && stage[0] === "Writing" ? stage[1]?.percent : stage;
          if (value === undefined || value === lastStage) return;
          // Keep the request and durable block in the bounded trace through
          // a full upload. A coalesced frame may skip an exact percentage.
          const previous = lastStage;
          lastStage = value;
          if (["Receiving","Verifying","Restarting","Idle","Unavailable"].includes(value)) mark(value.toLowerCase());
          if (Number.isInteger(value) && value >= 0 && value <= 100 &&
              (!Number.isInteger(previous) || Math.floor(previous / 20) !== Math.floor(value / 20))) {
            mark("write-frame", value);
          }
        });
      });
    },
  };
}
