import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

const full = ["network","native","services","efi","boot","media","install","rescue"].sort();

function plan(paths, options = {}) {
  const dir = mkdtempSync(join(tmpdir(), "guest-plan-"));
  try {
    const output = join(dir, "out");
    if (paths) writeFileSync(join(dir, "guest-paths"), paths.map(p => p + "\0").join(""));
    execFileSync("bash", [".github/ci/guest-plan.sh"], {env:{
      PATH:process.env.PATH, RUNNER_TEMP:dir, GITHUB_OUTPUT:output, GITHUB_STEP_SUMMARY:join(dir, "summary"),
      GITHUB_EVENT_NAME:"pull_request", TOOLCHAIN:"pinned", BOARD_ONLY:"false", HTTPS_BOOTS:"0", ...options,
    }});
    return Object.fromEntries(readFileSync(output, "utf8").trim().split("\n").map(line => {
      const [key, value] = line.split("=");
      return [key, JSON.parse(value)];
    }));
  } finally {
    rmSync(dir, {recursive:true, force:true});
  }
}

test("ordinary PRs boot the device and combine storage, board and firmware risks", () => {
  const smoke = {suites:["smoke"], board:false, storage:false};
  assert.deepEqual(plan(["apps/dashboard/main.mbt"]), smoke);
  assert.deepEqual(plan(["docs/testing.md","apps/network/store.mbt"]), {...smoke, storage:true});
  assert.deepEqual(plan(["apps/network/board.mbt"]), {...smoke, board:true});
  assert.deepEqual(plan(["apps/network/router.mbt","tests/e2e/dhcpclient.test.mjs"]), {
    ...smoke, suites:["network","smoke"],
  });
  assert.deepEqual(plan(["apps/network/internal/supervisor/controller.mbt"]), {
    ...smoke, suites:["services","smoke"],
  });
  assert.deepEqual(plan(["apps/rescue/server/server.mbt","apps/network/persistence.mbt"]), {
    board:true, storage:true, suites:["boot","efi","install","media","rescue","smoke"],
  });
});

test("the manager adapter and operation results retain the same update coverage", () => {
  for (const path of ["dashboard/update.mbt","operations/activity.mbt","operations/update.mbt"]) {
    assert.deepEqual(plan(["apps/manager/internal/" + path]).suites, ["boot","efi","install","smoke"], path);
  }
});

test("each embedded Rescue asset selects its firmware consumer independently", () => {
  for (const path of ["public/diagnostics.js","public/mark.webp","diagnostics/main.mbt"]) {
    assert.deepEqual(plan(["apps/dashboard/" + path]).suites, ["efi","rescue","smoke"], path);
  }
  for (const path of ["public/transfer.js","recovery/main.mbt","transfer/main.mbt"]) {
    assert.deepEqual(plan(["apps/dashboard/" + path]).suites, ["boot","efi","install","rescue","smoke"], path);
  }
  for (const path of ["libs/web/pages/update.mbt","apps/manager/rescue_pages/main.mbt","libs/model/ui/i18n.mbt"]) {
    assert.deepEqual(plan([path]).suites, ["efi","install","rescue","smoke"], path);
  }
});

test("shared inputs, unknown paths, main and normal dispatch retain all suites", () => {
  const all = {suites:full, board:true, storage:false};
  for (const path of [".github/workflows/guest.yml","tools/firmware.mbtx","moon.work","new\npath","apps/manager/moon.pkg"]) {
    assert.deepEqual(plan(["apps/network/store.mbt",path]), all);
  }
  for (const event of ["push","workflow_dispatch"]) {
    assert.deepEqual(plan(undefined, {GITHUB_EVENT_NAME:event}), all);
  }
  assert.throws(() => plan([]));
});

test("clean build and first-request dispatch keep their narrower runner plans", () => {
  assert.deepEqual(plan(undefined, {TOOLCHAIN:""}), {
    board:true, storage:false, suites:["all","rescue"],
  });
  const dispatch = {GITHUB_EVENT_NAME:"workflow_dispatch", HTTPS_BOOTS:"2"};
  assert.deepEqual(plan(undefined, dispatch), {board:false, storage:false, suites:["first-https"]});
  assert.throws(() => plan(undefined, {...dispatch, HTTPS_BOOTS:"51"}));
  assert.throws(() => plan(undefined, {...dispatch, BOARD_ONLY:"true"}));
});

test("a cold build runs the same native LAN checks as the two parallel jobs", () => {
  function commands(suite) {
    // Record the expanded arguments without booting a guest on the host runner.
    return execFileSync("bash", ["-c", `
      node() { echo "$OPENLEPUS_SERVICES node $*"; }
      moon() { echo "$OPENLEPUS_SERVICES moon $*"; }
      source .github/ci/lan.sh
    `], {encoding:"utf8", env:{OPENLEPUS_BUILD_DIR:".", MODE:"full", SUITE:suite}})
      .trim().split("\n").sort();
  }
  const all = commands("all");
  assert.deepEqual(all, [...commands("native"), ...commands("services")].sort());
  assert.equal(new Set(all).size, all.length);
  assert(all.every(command => command.startsWith("native ")));
  assert(all.includes("native node tests/service-layouts/prepare.mjs --native"));
  assert(all.includes("native node --test tests/service-layouts/providers.test.mjs"));
});

test("merge groups select suites across all queued changes", () => {
  const paths = ["apps/network/store.mbt", "apps/network/board.mbt", "docs/testing.md"];
  const queue = {GITHUB_EVENT_NAME:"merge_group"};
  assert.deepEqual(plan(paths, queue), {suites:["smoke"], board:true, storage:true});
  assert.throws(() => plan(undefined, queue));
});

test("guest startup failures, lost serial and cancellation release the machine and media", {timeout:10000}, async t => {
  const {ownGuest, withGuestDirectory} = await import("./guest-process.mjs");
  const {once} = await import("node:events");
  const {existsSync} = await import("node:fs");
  let directory;
  await assert.rejects(withGuestDirectory("partial", async dir => {
    directory = dir;
    writeFileSync(join(dir, "disk"), "temporary");
    await ownGuest(t, [], {program:join(dir, "missing")}).finish();
  }), {code:"ENOENT"});
  assert(!existsSync(directory));

  const script = 'process.stdout.end("boot diagnostic"); setInterval(() => {}, 1000)';
  const controller = new AbortController();
  let stops = 0;
  const guest = ownGuest(t, ["-e", script], {
    program:process.execPath, signal:controller.signal, beforeStop:() => stops++,
  });
  let tail = "";
  guest.vm.stdout.on("data", chunk => { tail += chunk; });
  await once(guest.vm.stdout, "end");
  assert.equal(tail, "boot diagnostic");
  controller.abort();
  await assert.rejects(guest.finish(), {name:"AbortError"});
  await guest.stop();
  assert.equal(stops, 1);
  assert.equal(guest.vm.signalCode, "SIGKILL");

  const silent = ownGuest(t, ["-e", "setInterval(() => {}, 1000)"], {
    program:process.execPath, timeout:250,
  });
  await assert.rejects(silent.finish(), /guest deadline exceeded/);
  assert.equal(silent.vm.signalCode, "SIGKILL");
});
