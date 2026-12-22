// Check one private UART capture. Never echo its contents or infer physical
// power, media identity or client reachability from a serial log alone.
import { fileURLToPath } from "node:url";

export const traceLimit = 512 * 1024;
const environment = ["TF environment", /^Reading from (?:redundant )?MMC\(0\)\.\.\. OK$/];
const hash = ["FIT hash", /^Verifying Hash Integrity \.\.\. sha256\+ OK$/];
const payload = block => ["TF block " + block, new RegExp(
  "^MMC read: dev # 0, block # " + block + ", count ([1-9][0-9]*) \\.\\.\\. \\1 blocks read: OK$"
)];
const loads = {
  raw: [payload(131072), payload(262144), payload(524288)],
  fit: [
    payload(131072),
    ["FIT kernel", /^## Loading kernel \(any\) from FIT Image /], hash,
    ["FIT ramdisk", /^## Loading ramdisk \(any\) from FIT Image /], hash,
    ["FIT device tree", /^## Loading fdt \(any\) from FIT Image /], hash,
  ],
};
const start = [
  ["reset vector", /^F0: 102B 0000$/],
  ["BootROM", /^F5: 0000 0000$/],
  ["SD BL2", /^NOTICE:\s+BL2: v\S+.*(?:mt7986-sdmmc|openlepus-sd-)/],
  ["cold reset", /^NOTICE:\s+WDT: Cold boot$/],
  ["U-Boot", /^U-Boot 20\d\d\./],
  environment, environment,
];
export const wiredIdentity = /^Wired device ([a-f0-9]{32}) certificate SHA256 ([a-f0-9]{64})$/m;
const identity = ["wired identity", wiredIdentity];
const linux = [
  ["Linux", /^Starting kernel \.\.\.$/],
  ["PID 1", /^init: ready pid=1$/],
];
const ready = [
  ["TF state", /^BPI-R3 microSD state and switch ports ready$/],
  ["HTTPS", /^https ready$/],
  ["routing", /^routing ready wan=wan lan=lan0$/],
];
const markers = [...start, ...loads.raw, ...loads.fit, ...linux, ...ready];
const failure = /System halt!|PANIC at PC|Kernel panic|init: fatal|Out of memory: Killed process|^ERROR:|TFTP from server|using default environment|MT7986>|U-Boot>|^=>|Bad Data Hash|sha256 error!|mmc fail to send stop cmd/i;

export function checkColdTrace(profile, data, {local = false} = {}) {
  if (!Object.hasOwn(loads, profile)) throw new Error("expected raw or fit");
  if (data.length > traceLimit) throw new Error("capture too large");
  const steps = [...start, ...loads[profile], ...linux, ...(local ? [identity] : []), ...ready];
  let device;
  let index = 0;
  let reading = false;
  for (const line of data.toString("latin1").split(/[\r\n]+/)) {
    let text = line.trim();
    if (steps[index] === environment) {
      // Some SDSC cards emit SSR diagnostics between the load and result.
      const prefix = "Loading Environment from MMC...";
      if (!reading && text.startsWith(prefix)) {
        reading = true;
        text = text.slice(prefix.length).trim();
      }
      if (reading && text === "unable to read ssr") continue;
      if (reading !== environment[1].test(text)) throw new Error("incomplete TF environment read");
    }
    if (/^ERROR:\s+MSDC:/.test(text)) throw new Error("BL2 MMC command failed");
    if (local && text.startsWith("Wired device")) {
      device = text.match(wiredIdentity);
      if (steps[index] !== identity || !device) {
        throw new Error("unexpected wired identity");
      }
    }
    if (steps[index]?.[1].test(text)) {
      reading = false;
      index++;
    } else if (failure.test(text) || markers.some(([, pattern]) => pattern.test(text)) ||
               /^(?:F0:|F5:|MMC read:|Loading Environment from MMC|Reading from (?:redundant )?MMC|Verifying Hash Integrity|NOTICE:\s+BL2: v)/.test(text)) {
      throw new Error("unexpected UART event at " + (steps[index]?.[0] ?? "end of boot"));
    }
  }
  if (index !== steps.length) throw new Error("missing " + steps[index][0]);
  return device;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  try {
    const chunks = [];
    let size = 0;
    for await (const chunk of process.stdin) {
      size += chunk.length;
      if (size > traceLimit) throw new Error("capture too large");
      chunks.push(chunk);
    }
    checkColdTrace(process.argv[2], Buffer.concat(chunks));
    console.log("Ordered TF startup markers complete");
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
