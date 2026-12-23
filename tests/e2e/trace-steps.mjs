import core from "./host/_build/js/debug/build/shared/shared.js";

export function testLogLevel(value = process.env.OPENLEPUS_TEST_LOG) {
  const level = core.log_level(value === undefined ? "error" : value);
  if (!level) throw Error("OPENLEPUS_TEST_LOG must be off, error, info or debug");
  return level;
}

export function testLog(t, level, outcome, summary, detail) {
  if (level === "off" || (outcome === "ok" && level === "error")) return;
  t.diagnostic(outcome === "ok" && level === "info" ? summary : detail());
}

export async function traceSteps(t, area, run) {
  const steps = core.new_steps(testLogLevel(), area);
  const start = performance.now();
  const elapsed = () => Math.round(performance.now() - start);
  function mark(label, ...values) {
    if (typeof label === "string") core.mark_json(steps, elapsed(), label,
      JSON.stringify(values.map(n => Number.isSafeInteger(n) ? n : null)));
  }
  function report(outcome) {
    const line = core.finish_steps(steps, elapsed(), outcome);
    if (line) t.diagnostic(line);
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

export function slotTrace(mark) {
  const progress = core.new_progress();
  return {
    onLine(line) {
      const label = core.slot_line(line);
      if (label) mark(label);
    },
    observePage(page) {
      for (const kind of ["request", "requestfailed", "response"]) {
        page.on(kind, event => {
          const label = core.slot_http(kind, event.url());
          if (label) mark(label, ...(kind === "response" ? [event.status()] : []));
        });
      }
      page.on("observation", feed => {
        feed.on("close", () => mark("feed-closed"));
        feed.on("frame", ({payload}) => {
          const [label, value] = core.slot_frame(progress, payload).split("=");
          if (label) mark(label, ...(value === undefined ? [] : [Number(value)]));
        });
      });
    },
  };
}
