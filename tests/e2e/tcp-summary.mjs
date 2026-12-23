import core from "./host/_build/js/debug/build/shared/shared.js";

export function tcpSummary(text, port) {
  return Number.isInteger(port) ? core.tcp_summary(text, port) : "no-syn";
}
