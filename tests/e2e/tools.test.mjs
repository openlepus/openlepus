import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, relative, resolve } from "node:path";
import test from "node:test";
import { pathToFileURL } from "node:url";
import { buildPath } from "./artifacts.mjs";
import { setupCard } from "./setup-card.mjs";

function tool(name, args, options = {}) {
  return spawnSync("moon", ["run", "tools/" + name + ".mbtx", "--", ...args],
    {encoding:"utf8", timeout:30000, ...options});
}

function drivers(dir, ...names) {
  const result = spawnSync("moon", ["run", "tools/driver.mbtx", "--target", "llvm", "--",
    "install", ...names.map(name => dir + "/" + name)], {encoding:"utf8", timeout:60000});
  assert.equal(result.status, 0, result.stderr);
}

test("the launcher and tests use only the selected build directory", t => {
  const original = process.env.OPENLEPUS_BUILD_DIR;
  t.after(() => {
    if (original === undefined) delete process.env.OPENLEPUS_BUILD_DIR;
    else process.env.OPENLEPUS_BUILD_DIR = original;
  });
  delete process.env.OPENLEPUS_BUILD_DIR;
  assert.equal(buildPath("pages"), resolve("_build/pages"));
  process.env.OPENLEPUS_BUILD_DIR = "";
  assert.equal(buildPath("pages"), resolve("_build/pages"));

  const root = mkdtempSync(tmpdir() + "/openlepus build-");
  t.after(() => rmSync(root, { recursive: true, force: true }));
  writeFileSync(root + "/qemu-system-aarch64", '#!/bin/sh\nprintf "%s\\n" "$@"\n', { mode: 0o700 });
  const launch = () => tool("run", ["guest"], {
    env: { ...process.env, PATH: root + ":" + process.env.PATH },
  });
  process.env.OPENLEPUS_BUILD_DIR = relative(process.cwd(), root);
  const missing = launch();
  assert.equal(missing.status, 1);
  assert.match(missing.stderr, /Build the kernel/);
  const kernel = root + "/kernel/out/arch/arm64/boot/Image";
  const archive = root + "/kernel/initramfs.cpio";
  mkdirSync(dirname(kernel), { recursive: true });
  writeFileSync(kernel, "");
  mkdirSync(archive);
  const directory = launch();
  assert.equal(directory.status, 1);
  assert.match(directory.stderr, /Build the kernel/);
  rmSync(archive, {recursive:true});
  writeFileSync(archive, "");
  for (const dir of [process.env.OPENLEPUS_BUILD_DIR, root]) {
    process.env.OPENLEPUS_BUILD_DIR = dir;
    const result = launch();
    assert.equal(result.status, 0, result.stderr);
    const args = result.stdout.trim().split("\n");
    assert.equal(buildPath("kernel/out/arch/arm64/boot/Image"), kernel);
    assert.equal(buildPath("kernel/initramfs.cpio"), archive);
    assert.equal(resolve(args[args.indexOf("-kernel") + 1]), kernel);
    assert.equal(resolve(args[args.indexOf("-initrd") + 1]), archive);
  }
});

test("system trials use the same emulator for version checks and guest launches", t => {
  const root = mkdtempSync(tmpdir() + "/openlepus emulators-");
  t.after(() => rmSync(root, {recursive:true, force:true}));
  for (const input of ["kernel/out/arch/arm64/boot/Image", "kernel/initramfs.cpio", "lab.cpio",
    "admin/router.cpio", "wired/router.cpio", "wired/identity.cpio", "wired/boot.cpio"]) {
    mkdirSync(dirname(root + "/" + input), {recursive:true});
    writeFileSync(root + "/" + input, input);
  }
  const bin = root + "/qemu/bin";
  mkdirSync(bin, {recursive:true});
  const executable = (name, command) =>
    writeFileSync(name, "#!/bin/sh\n" + command + "\n", {mode:0o700});
  executable(bin + "/qemu-system-aarch64", "echo emulator-pinned");
  executable(root + "/node", "exec qemu-system-aarch64 --version");
  const env = {...process.env, OPENLEPUS_BUILD_DIR:root, PATH:root + ":" + process.env.PATH};
  delete env.GITHUB_STEP_SUMMARY;
  function versions(mode) {
    const result = tool("run", ["test", mode], {env});
    assert.equal(result.status, 0, result.stderr);
    return result.stdout.split("\n").filter(line => line.startsWith("emulator-"));
  }
  assert.deepEqual(versions("--quick"), Array(3).fill("emulator-pinned"));
  executable(root + "/qemu-system-aarch64", "echo emulator-baseline");
  assert.deepEqual(versions("--compare"), [
    ...Array(4).fill("emulator-baseline"), ...Array(4).fill("emulator-pinned"),
  ]);
  executable(root + "/qemu-system-aarch64", "echo emulator-pinned");
  const same = tool("run", ["test", "--compare"], {env});
  assert.notEqual(same.status, 0);
  assert.match(same.stderr, /Select a different baseline/);
});

test("build plans preserve paths and stop at a corrupt EFI cache entry", t => {
  const root = mkdtempSync(tmpdir() + "/openlepus build | cache-");
  t.after(() => rmSync(root, {recursive:true, force:true}));
  const run = (name, ...args) => tool(name, args, {
    env: {...process.env, OPENLEPUS_BUILD_DIR:relative(process.cwd(), root)},
  });
  const checked = new Set();
  for (const [name, ...target] of [
    ["build", "arm64", "guest"], ["run", "probe", "rescue"], ["run", "test", "--compare"],
    ["build", "qemu"], ["build", "qemu", "bpi-r3"], ["build", "kernel", "bpi-r3"],
    ["build", "arm64", "device"], ["build", "arm64", "probe"], ["image", "device"], ["image", "bpi-r3"],
    ["image", "device", "--watchdog"], ["image", "bpi-r3", "--watchdog"],
    ["image", "factory", "--direct"], ["image", "factory", "--direct", "--lab-reference"],
    ["image", "factory", "--efi", "--lab-reference"],
    ["image", "update", "test-2", "--direct", "--lab-reference", "--pad-test"],
    ["firmware", "loader"], ["firmware", "rescue"], ["firmware", "rescue", "--direct"],
    ["build", "board-check"], ["run", "coverage", "--ci"],
  ]) {
    const preview = run(name, "--preview", ...target);
    assert.equal(preview.status, 0, preview.stderr);
    assert(!preview.stdout.includes("openlepus build"));
    if (name === "firmware") assert.match(preview.stdout, /lld-link .*\/timestamp:0 /);
    if (checked.has(name)) continue;
    checked.add(name);
    const help = run(name, "--help");
    assert.equal(help.status, 0, help.stderr);
    assert(help.stdout.includes("tools/" + name + ".mbtx"));
    const invalid = run(name, "--preview", "--jobs", "0", ...target);
    assert.notEqual(invalid.status, 0);
    assert.match(invalid.stderr, /--jobs.*positive integer/);
    const graph = run(name, "--mermaid", ...target);
    assert.equal(graph.status, 0, graph.stderr);
    assert.match(graph.stdout, /^flowchart LR/);
    assert(!graph.stdout.includes("openlepus build"));
    const dot = run(name, "--dot", "--jobs", "1", ...target);
    assert.equal(dot.status, 0, dot.stderr);
    assert.match(dot.stdout, /^digraph /);
    assert(!dot.stdout.includes("openlepus build"));
  }
  assert.notEqual(run("image", "--preview", "factory", "--direct", "--lab-reference", "--lab-reference").status, 0);
  assert.notEqual(run("image", "--preview", "factory", "--direct", "--native-shell", "--lab-reference").status, 0);
  assert.notEqual(run("image", "--preview", "update", "test-2", "--direct", "--maintenance-installation", "--lab-reference").status, 0);
  assert.notEqual(run("image", "--preview", "device", "--watchdog", "--hardware").status, 0);
  assert.notEqual(run("image", "--preview", "bpi-r3", "--watchdog", "--hardware", "macs").status, 0);
  assert.notEqual(run("firmware", "http", root + "/absent.fd").status, 0);
  assert.deepEqual(readdirSync(root), []);
  mkdirSync(root + "/efi");
  const archive = root + "/efi/headers.deb";
  writeFileSync(archive, "corrupt");
  const build = run("firmware", "loader");
  assert.notEqual(build.status, 0);
  assert(build.stderr.includes("Checksum failed for " + archive), build.stderr);
  assert.match(build.stderr, /Verify EFI sources exited with status 1/);
  assert.deepEqual(readdirSync(root + "/efi"), ["headers.deb"]);
});

test("each build makes a private offline setup card without logging its contents", t => {
  const dir = mkdtempSync(tmpdir() + "/openlepus cards-");
  t.after(() => rmSync(dir, {recursive:true, force:true}));
  const cards = ["first","second"].map(name => {
    const path = dir + "/" + name;
    const result = tool("image", ["identity", path, "Direct EFI"]);
    assert.equal(result.status, 0, result.stderr);
    const log = result.stdout + result.stderr;
    const card = setupCard(path);
    const html = readFileSync(path + "/setup.html", "utf8");
    assert.equal(statSync(path + "/setup.html").mode & 0o777, 0o600);
    assert(html.includes('lang="zh-CN"') && html.includes('lang="en"'));
    assert(!/<script|<form|src=/i.test(html));
    assert(card.lan === "https://10.42.0.1:443/" && card.loopback === "https://127.0.0.1:9443/");
    for (const field of [card.fingerprint, card.device]) assert(!log.includes(field));
    return card;
  });
  for (const field of ["fingerprint","device"]) assert(cards[0][field] !== cards[1][field]);
});

test("Web Rescue test flags reject invalid or incompatible profiles before building", t => {
  const dir = mkdtempSync(tmpdir() + "/openlepus-rescue-flags-");
  t.after(() => rmSync(dir, {recursive:true, force:true}));
  for (const [probe, metrics, args, dhcp = "0", dns = "0"] of [
    ["yes", "0", []], ["0", "2", ["--direct"]],
    ["1", "0", ["--media-test"]], ["0", "1", ["--media-test"]],
    ["0", "0", [], "yes"], ["1", "0", [], "1"],
    ["0", "0", ["--media-test"], "1"],
    ["0", "0", [], "0", "1"], ["0", "1", ["--recovery"], "1", "yes"],
    ["1", "0", [], "1", "1"], ["0", "0", ["--media-test"], "1", "1"],
  ]) {
    const result = tool("firmware", ["rescue", ...args], {
      env: {...process.env, OPENLEPUS_BUILD_DIR:dir, OPENLEPUS_RESCUE_PROBE:probe,
        OPENLEPUS_RESCUE_METRICS:metrics, OPENLEPUS_RESCUE_DHCP:dhcp,
        OPENLEPUS_RESCUE_DNS:dns},
    });
    assert.equal(result.status, 2, result.stderr);
    assert.deepEqual(readdirSync(dir), []);
  }
});

test("ARM64 compilation keeps its target when moonc uses a response file", t => {
  const dir = mkdtempSync(tmpdir() + "/openlepus compiler-");
  t.after(() => rmSync(dir, { recursive:true, force:true }));
  writeFileSync(dir + "/moonc", '#!/bin/sh\nprintf "%s\\n" "$@"\n', {mode:0o700});
  drivers(dir, "arm64-moonc");
  const response = dir + "/large invocation.rsp";
  const target = ["-llvm-target", "aarch64-unknown-linux-musl", "-llvm-opt", "2"];
  for (const command of ["link-core", "build-package"]) {
    const direct = [command, "-o", "object path"];
    const contents = direct.join("\n") + "\n";
    writeFileSync(response, contents);
    for (const args of [direct, ["-rsp-file", response]]) {
      const result = spawnSync(dir + "/arm64-moonc", args, {
        env:{PATH:dir + ":" + process.env.PATH}, encoding:"utf8", timeout:3000,
      });
      assert.equal(result.status, 0, result.stderr);
      const expected = command === "link-core" ? [...args, ...target] : args;
      assert.deepEqual(result.stdout.trimEnd().split("\n"), expected);
      assert.equal(readFileSync(response, "utf8"), contents);
    }
  }
  for (const [cmd, code] of [["exit 42", 42], ["kill -TERM $$", 143]]) {
    writeFileSync(dir + "/moonc", "#!/bin/sh\n" + cmd + "\n");
    const result = spawnSync(dir + "/arm64-moonc", ["build-package"], {
      env:{PATH:dir + ":" + process.env.PATH}, encoding:"utf8", timeout:3000,
    });
    assert.equal(result.status, code, result.stderr);
  }
});

test("ARM64 links use the target builtins after musl and leave compile-only calls alone", t => {
  const root = mkdtempSync(tmpdir() + "/openlepus sysroot-");
  t.after(() => rmSync(root, {recursive:true, force:true}));
  writeFileSync(root + "/clang", '#!/bin/sh\nprintf "%s\\n" "$@"\n', {mode:0o700});
  drivers(root, "aarch64-linux-musl-clang");
  function driver(...args) {
    const result = spawnSync(root + "/aarch64-linux-musl-clang", args, {
      env:{PATH:root + ":" + process.env.PATH, OPENLEPUS_SYSROOT:root},
      encoding:"utf8", timeout:3000,
    });
    assert.equal(result.status, 0, result.stderr);
    const flags = result.stdout.trimEnd().split("\n");
    assert(flags.includes("--target=aarch64-linux-musl"));
    assert(flags.includes("--sysroot=" + root));
    return flags;
  }
  const compile = driver("-c", "runtime source.c");
  assert.deepEqual(compile.slice(-2), ["-c", "runtime source.c"]);
  assert(!compile.some(arg => arg.endsWith(".a") || arg.endsWith(".o")));
  const link = driver("runtime object.o");
  for (const flag of ["-static", "-nostdlib", "-fuse-ld=lld"]) assert(link.includes(flag));
  assert.deepEqual(link.slice(-4), [
    "runtime object.o", "-lc", root + "/libclang_rt.builtins-aarch64.a",
    root + "/usr/lib/aarch64-linux-musl/crtn.o",
  ]);
});

test("the guest launcher rejects invalid arguments before starting QEMU", () => {
  for (const args of [["1023"], ["65536"], ["0x401"], ["8787", "127"],
    ["8787", "4097"], ["8787", ""], ["8787", "512", "extra"]]) {
    const result = tool("run", ["guest", ...args]);
    assert.equal(result.status, 2);
    assert.match(result.stderr, /Usage: moon run tools\/run\.mbtx -- guest/);
  }
});

test("downloads publish only verified bytes and recheck cache hits without the network", t => {
  const root = mkdtempSync(tmpdir() + "/openlepus-tools-");
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const source = root + "/local source";
  const cached = root + "/cached file";
  const contents = "fixture\n";
  const digest = createHash("sha256").update(contents).digest("hex");
  const run = () => tool("build", ["fetch", cached, digest, pathToFileURL(source).href]);
  writeFileSync(source, "corrupt");
  assert.equal(run().status, 1);
  assert.deepEqual(readdirSync(root), ["local source"]);
  writeFileSync(source, contents);
  assert.equal(run().status, 0);
  assert.equal(readFileSync(cached, "utf8"), contents);
  rmSync(source);
  assert.equal(run().status, 0);
  writeFileSync(cached, "corrupt");
  const rejected = run();
  assert.equal(rejected.status, 1);
  assert.match(rejected.stderr, /Checksum failed/);
  assert.deepEqual(readdirSync(root), ["cached file"]);
});

test("E2E plans preserve Node filters, shard boundaries and file order", () => {
  const preview = (...args) => {
    const result = tool("e2e", ["--preview", ...args]);
    assert.equal(result.status, 0, result.stderr);
    return JSON.parse(result.stdout);
  };
  assert.deepEqual(preview("installed", "--test-shard=1/2"), [
    "--test", "--test-concurrency=2", "--test-shard=1/2",
    "tests/e2e/firmware.test.mjs", "tests/e2e/fallback.test.mjs",
  ]);
  assert.deepEqual(preview("native-routing"), [
    "--test", "--test-name-pattern=WAN DHCP|service readiness|wired device (answers DHCP|leases to)|interrupted network",
    "tests/e2e/routing.test.mjs",
  ]);
  assert.deepEqual(preview("rescue-subscription"), ["--test", "tests/e2e/rescue-subscription.test.mjs"]);
  assert.notEqual(tool("e2e", ["--preview", "../outside"]).status, 0);
});

test("E2E failure keeps diagnostics and a deadline cancels the test child", t => {
  const cwd = mkdtempSync(join(tmpdir(), "openlepus e2e-"));
  t.after(() => rmSync(cwd, {recursive:true, force:true}));
  mkdirSync(join(cwd, "tests/e2e"), {recursive:true});
  const fixture = join(cwd, "tests/e2e/fixture.test.mjs");
  // Node suppresses recursive --test runs inside a test worker.
  const env = {...process.env};
  delete env.NODE_TEST_CONTEXT;
  const run = (...options) => spawnSync("moon", [
    "run", resolve("tools/e2e.mbtx"), "--", ...options, "fixture",
  ], {cwd, env, encoding:"utf8", timeout:15000});
  writeFileSync(fixture, 'throw Error("deliberate fixture failure");');
  const failure = run();
  assert.equal(failure.status, 1);
  assert.match(failure.stdout + failure.stderr, /deliberate fixture failure/);
  writeFileSync(fixture, `
    import {writeFileSync} from "node:fs";
    writeFileSync("child", String(process.pid));
    setTimeout(() => {}, 10000);
  `);
  const timeout = run("--timeout-ms", "1500");
  assert.equal(timeout.status, 1);
  assert.match(timeout.stderr, /TimeoutError/);
  const pid = Number(readFileSync(join(cwd, "child"), "utf8"));
  assert.throws(() => process.kill(pid, 0), {code:"ESRCH"});
});
