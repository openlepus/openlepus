// The last prerequisite to finish starts each interval. The two serial
// streams report independently, so a reply can precede the checkpoint.
export function stages(path) {
  const firmware = [];
  if (path === "Direct EFI") {
    firmware.push(["slot"], ["kernel-read", "slot"], ["kernel-verified", "kernel-read"],
      ["archive-read", "kernel-verified"], ["archive-verified", "archive-read"],
      ["handoff", "archive-verified"]);
  } else if (path === "EFI") {
    firmware.push(["slot"], ["kernel-read", "slot"], ["handoff", "kernel-read"]);
  }
  return [
    ...firmware,
    firmware.length ? ["linux", "handoff"] : ["linux"],
    ["unpack", "linux"],
    ["initrd", "unpack"],
    ["init", "initrd"],
    ["pid1", "init"],
    ["owner", "pid1"],
    ["ports", "owner"],
    ["settings", "owner"],
    ["wan", "ports", "settings"],
    ["route", "wan"],
    ["lan", "ports", "settings"],
    ["policy", "ports", "settings"],
    ["forwarding-enabled", "route", "lan", "policy"],
    ["forwarded", "forwarding-enabled"],
    ["dhcp-dns", "lan", "policy"],
    ["https", "lan", "policy"],
    ["routing", "forwarding-enabled", "dhcp-dns", "https"],
  ];
}

const banners = [
  ["slot", /OpenLepus EFI: checking slot A trial=0|OpenLepus EFI: selected slot A/],
  ["kernel-read", /OpenLepus(?: EFI)?: kernel read/],
  ["kernel-verified", /OpenLepus EFI: kernel verified/],
  ["archive-read", /OpenLepus EFI: archive read/],
  ["archive-verified", /OpenLepus EFI: archive verified/],
  ["handoff", /OpenLepus EFI: start slot A trial=0|OpenLepus EFI: Linux EFI stub/],
  ["linux", /Booting Linux on physical CPU/],
  ["unpack", /Unpacking initramfs/],
  ["initrd", /Freeing initrd memory/],
  ["init", /Run \/(?:init|observer) as init process/],
  ["pid1", /^init: ready pid=1$/],
  ["routing", /^routing ready /],
];

export class ForwardingTrace {
  sequence = 0;
  down = false;

  get connected() {
    return this.times.has("forwarded") && !this.down;
  }

  begin(phase, started) {
    this.phase = phase;
    this.started = started;
    this.times = new Map();
    // Peers already reported a loss before cold boot. Require a new loss
    // after the reboot command, as the previous kernel may still forward.
    if (phase === "warm") this.down = false;
  }

  observe(role, line, now) {
    let name;
    if (role === "client") {
      const match = /^forwarding (up|down) ([1-9]\d*)$/.exec(line);
      if (!match || Number(match[2]) <= this.sequence) return;
      this.sequence = Number(match[2]);
      const recovery = this.down && match[1] === "up";
      this.down = match[1] === "down";
      if (!recovery || !this.times?.has("pid1")) return;
      name = "forwarded";
    } else if (role === "router") {
      name = /^startup (owner|ports|settings|wan|route|lan|policy|forwarding-enabled|dhcp-dns|https)$/.exec(line)?.[1] ??
        banners.find(([,pattern]) => pattern.test(line))?.[0];
    }
    if (name && !this.times.has(name)) this.times.set(name, Math.round(now - this.started));
  }
}
