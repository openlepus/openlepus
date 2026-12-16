import test from "node:test";
import { checkDhcp } from "./dhcp-cases.mjs";
import { serviceLan } from "./service-client.mjs";

test("isolated DHCPv4 lifecycle, delivery and allocation", {timeout:90000}, async t => {
  const {path, scope} = await serviceLan(t, true);
  await checkDhcp(t, path, scope);
});
