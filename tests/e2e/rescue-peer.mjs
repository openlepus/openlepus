import assert from "node:assert/strict";
import { boot } from "./router-lab.mjs";

// The guest owns the only NIC opposite Rescue. Its serial console accepts
// route numbers and cancellations, never browser headers or destinations.
const routes = ["", "/", "/en", "/mark.webp", "/diagnostics.js", "/diagnostics.wasm", "/events"];

export async function withRescuePeer(t, dir, mode, check) {
  let connected, fail;
  const ready = new Promise(resolve => { connected = resolve; });
  const failed = new Promise((_, reject) => { fail = reject; });
  const channels = new Map();
  const named = mode === "dns" || mode === "dns-auto";
  let automatic;
  const automaticallyRenewed = new Promise(resolve => { automatic = resolve; });
  const resolved = new Set();
  let slowest = 0;
  let issued = 0, address, renewal;
  const vm = boot(t, dir, "rescue-client", [["lan", "03:02"]], undefined, {
    radios:0, rescueMode:mode,
    onLine(line) {
      if (line.startsWith("lease-check ")) {
        t.diagnostic(line);
        return;
      }
      if (!line.startsWith("wr ")) return;
      try {
        receive(line);
      } catch (error) {
        fail(error);
      }
    },
  });

  function receive(line) {
    if (line.startsWith("wr bound ") || line.startsWith("wr static ")) {
      assert.equal(address, undefined, "client restarted");
      if (mode === "dhcp" || named) {
        const [, ip, ms] = /^wr bound (10\.0\.2\.3[2-5]) (\d+)$/.exec(line) || [];
        assert(Number(ms) < 2000, line);
        address = ip;
        const options = named ? "no router, DNS 10.0.2.15" : "no router or DNS";
        t.diagnostic("DHCP " + ip + " from 10.0.2.15/24, up to 60 s, " + options + ", bound in " + ms + " ms");
      } else {
        assert.equal(line, "wr static 10.0.2.20");
        address = "10.0.2.20";
        t.diagnostic("No lease, explicit static client " + address + "/24");
      }
      connected();
      return;
    }
    // A successful request must have its own lookup, including the
    // post-renewal lookup while a read-only disk scan is still in flight.
    if (line.startsWith("wr resolved ")) {
      const [, key, ms] = /^wr resolved (\d+) 10\.0\.2\.15 10\.0\.2\.15 (\d+)$/.exec(line) || [];
      const id = Number(key);
      assert(named && !resolved.has(id) && Number(ms) < 2000, line);
      assert(channels.has(id) || renewal?.id === id, line);
      resolved.add(id);
      slowest = Math.max(slowest, Number(ms));
      return;
    }
    if (line.startsWith("wr renewed ")) {
      const [, id, ip, ms] = /^wr renewed (\d+) (\S+) (\d+)$/.exec(line) || [];
      assert(renewal && renewal.id === Number(id) && ip === address && Number(ms) < 2000, line);
      if (named) assert(resolved.has(renewal.id), "missing DNS lookup after renewal");
      t.diagnostic("Renewed " + ip + " in " + ms + " ms");
      renewal.resolve();
      renewal = undefined;
      return;
    }
    if (line.startsWith("wr automatic ")) {
      const [, ip, ms] = /^wr automatic (10\.0\.2\.3[2-5]) 10\.0\.2\.15 (\d+)$/.exec(line) || [];
      assert(mode === "dns-auto" && ip === address && Number(ms) >= 29000 && Number(ms) < 40000, line);
      automatic({address:ip, ms:Number(ms)});
      return;
    }
    const match = /^wr (?:data (\d+) ((?:[a-f0-9]{2}){1,1024})|end (\d+))$/.exec(line);
    assert(match, line.slice(0, 120));
    const id = Number(match[1] || match[3]);
    assert(channels.has(id), "unknown Rescue channel " + id);
    const sink = channels.get(id);
    if (match[2]) {
      if (named) assert(resolved.has(id), "missing DNS lookup before HTTP");
      sink?.write(Buffer.from(match[2], "hex"));
    } else {
      channels.delete(id);
      sink?.end();
    }
  }

  // IDs never wrap during one boot. Retain cancelled slots until the
  // matching terminal frame so in-flight chunks cannot reach a new page.
  function send(id, route) {
    assert(id > 0 && id <= 31);
    vm.send(String.fromCharCode(64 + id, 64 + route));
  }
  const peer = {
    failed,
    automatic() {
      assert.equal(mode, "dns-auto");
      return Promise.race([automaticallyRenewed, failed]);
    },
    open(path, sink) {
      const route = path === "/check" ? 8 : routes.indexOf(path);
      if (route <= 0) return false;
      if (issued === 31) {
        fail(new Error("Rescue channel limit"));
        return false;
      }
      const id = ++issued;
      channels.set(id, sink);
      send(id, route);
      sink.once("close", () => {
        if (channels.has(id)) {
          channels.set(id, null);
          send(id, 0);
        }
      });
      return true;
    },
    async renew() {
      assert(mode !== "dns-auto" && (mode === "dhcp" || named) && !renewal);
      const id = ++issued;
      const acknowledgement = new Promise(resolve => { renewal = {id, resolve}; });
      send(id, 7);
      await Promise.race([acknowledgement, failed]);
    },
  };
  const timer = setTimeout(() => fail(new Error("Rescue peer timed out")), 45000);
  try {
    await Promise.race([ready, failed]);
    await check(peer);
    if (named) {
      assert(resolved.size > 0);
      t.diagnostic("rescue.test via the leased resolver, " + resolved.size +
        " client lookups, slowest " + slowest + " ms");
    }
  } finally {
    clearTimeout(timer);
    channels.clear();
    await vm.stop();
  }
}
