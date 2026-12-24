import assert from "node:assert/strict";
import test from "node:test";
import { client } from "../service-layouts/lab/dhcp-client.mjs";
import { firmware, servicesProfile } from "../service-layouts/lab/router-lab.mjs";
import { clientLab, questions as bank, checkAnswer, lanPss } from "./client-lab.mjs";

// Preserve the original 32 names and cross-client cache order.
const questions = bank.slice(0, 32);

async function measure(t, timings, memory) {
  const {router, link, wan} = await clientLab(t, questions.length);
  const {forwards} = wan;
  const peers = [client(1), client(2)];
  const leases = [await link.bind(peers[0]), await link.bind(peers[1])];
  assert.notDeepEqual(leases[0].address, leases[1].address);
  router.send("owner-status");
  await router.expect(/^owner: lan-dns=1 radio-dns=0 proxy=1 ap=0 station=0$/);
  await router.expect(/^owner: lan-dhcp=1 radio-dhcp=0$/);
  const samples = [await lanPss(router)];
  for (const phase of ["cold","warm"]) {
    for (const [i, question] of questions.entries()) {
      const peer = (i + (phase === "warm" ? 1 : 0)) % 2;
      const query = Buffer.from([0x30 + peer,i, 1,0, 0,1, 0,0, 0,0, 0,0, ...question]);
      const start = performance.now();
      const reply = await link.dns(peers[peer], leases[peer].address, query);
      const ms = performance.now() - start;
      checkAnswer(reply, query, i);
      assert.equal(forwards[i], 1, phase + " query " + i);
      timings[phase].push(ms);
    }
    samples.push(await lanPss(router));
  }
  assert.deepEqual(forwards, questions.map(() => 1));
  for (const row of samples) {
    assert.equal(row.dns, samples[0].dns);
    assert.equal(row.dhcp, samples[0].dhcp);
  }
  memory.push(...samples);
  t.diagnostic("upstream=" + forwards.length + " LAN PSS KiB before/cold/warm " + JSON.stringify(samples));
}

test(servicesProfile + " forwards cold DNS queries and reuses answers across two leases", async t => {
  assert(!firmware);
  const boots = Number(process.env.OPENLEPUS_BOOT_RUNS ?? 1);
  assert(Number.isInteger(boots) && boots >= 1 && boots <= 100);
  const timings = {cold:[], warm:[]}, memory = [];
  for (let i = 1; i <= boots; i++) {
    await t.test("boot " + i, {timeout:60000}, child => measure(child, timings, memory));
  }
  assert.equal(memory.length, boots * 3);
  for (const [phase, ms] of Object.entries(timings)) {
    assert.equal(ms.length, boots * questions.length);
    // Preserve sample order for comparisons that alternate providers
    // between boots. Never pool percentiles from separate runs.
    t.diagnostic(phase + " samples_us " + JSON.stringify(ms.map(v => Math.round(v * 1000))));
    ms.sort((a, b) => a - b);
    const rank = p => ms[Math.ceil(p * ms.length) - 1].toFixed(3);
    t.diagnostic(phase + " UDP ms n=" + ms.length + " p50=" + rank(.5) + " p95=" + rank(.95));
  }
  const peak = key => Math.max(...memory.map(s => s[key]));
  t.diagnostic("sampled LAN PSS peak KiB DNS=" + peak("dnsKiB") + " total=" + peak("totalKiB"));
});
