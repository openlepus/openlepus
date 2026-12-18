import { mkdir, writeFile } from "node:fs/promises";

// Match Settings::initial. Fixtures override only the fields under test.
export const initialWired = Object.freeze({
  wan_mode:"Static", wan:"192.0.2.2", wan_prefix:24,
  gateway:"192.0.2.1", resolver:"192.0.2.1",
  lan:"10.42.0.1", lan_prefix:24,
  first:"10.42.0.100", last:"10.42.0.150", allow_http:true,
});

export async function readOnlyWired(dir) {
  // A non-default pool distinguishes a read-only mount from an empty directory.
  await mkdir(dir + "/seed");
  await writeFile(dir + "/seed/settings", JSON.stringify({
    ...initialWired, last:"10.42.0.141",
  }));
  return {wan:"eth1", lan:"eth0", stateDisk:"read-only"};
}
