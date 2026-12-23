import core from "./host/_build/js/debug/build/shared/shared.js";

export const stages = path => JSON.parse(core.stage_list(path));

export class ForwardingTrace {
  #trace = core.new_forwarding();

  get connected() { return Boolean(core.connected(this.#trace)); }

  begin(phase, start) {
    this.phase = phase;
    this.times = new Map();
    core.begin_boot(this.#trace, phase, start);
  }

  observe(role, line, now) {
    const mark = core.observe(this.#trace, role, line, now);
    if (mark) this.times.set(...JSON.parse(mark));
  }
}
