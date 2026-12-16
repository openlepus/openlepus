import assert from "node:assert/strict";
import test from "node:test";
import { wanLease } from "../e2e/uplink.mjs";
import { manifest, sameRoles, snapshot } from "./roles.mjs";

const layout = process.env.OPENLEPUS_LAYOUT;
assert(["separate","family"].includes(layout));
const plan = manifest(layout);
test(layout + " WAN lease, owner replacement, NAK and static recovery",
  {timeout:520000}, t => wanLease(t, {
    layout,
    async observeOwner(router) {
      const before = await snapshot(router, plan);
      return async pid => {
        assert.equal(before.children.network.pid, pid);
        const after = await snapshot(router, plan);
        sameRoles(before, after, ["network","dhcp","dns"]);
        t.diagnostic("controller and both fixtures replaced with manager PID " + after.children.manager.pid + " intact");
      };
    },
  }));
