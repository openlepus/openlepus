import core from "./host/_build/js/debug/build/shared/shared.js";

export function forwardingSummary(path, rows, profile = path) {
  const samples = rows.map(({phase, times}) => [phase, Object.fromEntries(times)]);
  return core.summary_json(path, JSON.stringify(samples), profile);
}
