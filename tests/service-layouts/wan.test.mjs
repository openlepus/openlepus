import assert from "node:assert/strict";
import test from "node:test";
import { wanLease } from "../e2e/uplink.mjs";
import { manifest, sameRoles, snapshot } from "./roles.mjs";

const layout = process.env.OPENLEPUS_LAYOUT;
const plan = manifest(layout);
let transition;
test(layout + " WAN lease, owner replacement, NAK and static recovery",
  {timeout:520000}, t => wanLease(t, {
    layout,
    onLine(line) {
      if (!transition || transition.next) return;
      const exit = line.match(/^init: reaped pid=(\d+) status=/);
      if (exit) transition.retiring.delete(Number(exit[1]));
      const start = line.match(/^init: owner pid=(\d+)$/);
      if (start) transition.next = Number(start[1]);
    },
    async observeOwner(router) {
      const before = await snapshot(router, plan);
      transition = {retiring:new Set()};
      for (const role of ["network", "dhcp", "dns"]) {
        if (plan.roles[role].parent === "init") transition.retiring.add(before.children[role].pid);
      }
      return async pid => {
        assert.equal(before.children.network.pid, pid);
        const after = await snapshot(router, plan);
        assert.equal(after.children.network.pid, transition.next);
        assert.equal(transition.retiring.size, 0, "controller launched before the old generation drained");
        sameRoles(before, after, ["network","dhcp","dns","https"]);
        t.diagnostic("controller, HTTPS and both fixtures replaced with manager PID " + after.children.manager.pid + " intact");
      };
    },
  }));
