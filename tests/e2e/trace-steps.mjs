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
