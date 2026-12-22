import test from "node:test";
import {linuxFixture} from "./linux-fixture.mjs";

test("typed netlink writes and observes an isolated ARM64 guest interface", {timeout:45000}, async t => {
  await linuxFixture(t, {
    name:"netlink", append:"OPENLEPUS_NETLINK_FIXTURE=1", marker:"NETLINK MUTATION: PASS",
    network:() => [
      "-netdev", "user,id=isolated,restrict=on", "-device", "virtio-net-device,netdev=isolated",
      "-netdev", "user,id=other,restrict=on", "-device", "virtio-net-device,netdev=other",
    ],
  });
});
