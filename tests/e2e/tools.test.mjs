import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, relative, resolve } from "node:path";
import test from "node:test";
import { pathToFileURL } from "node:url";
import { buildPath } from "./artifacts.mjs";
import { setupCard } from "./setup-card.mjs";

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
  const launch = () => spawnSync("tools/virt.sh", [], {
    env: { ...process.env, PATH: root + ":" + process.env.PATH },
    encoding: "utf8", timeout: 3000,
  });
  process.env.OPENLEPUS_BUILD_DIR = relative(process.cwd(), root);
  const missing = launch();
  assert.equal(missing.status, 1);
  assert.match(missing.stderr, /Build the kernel/);
  const kernel = root + "/kernel/out/arch/arm64/boot/Image";
  const archive = root + "/kernel/initramfs.cpio";
  mkdirSync(dirname(kernel), { recursive: true });
  writeFileSync(kernel, "");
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

test("build plans preserve paths and stop at a corrupt EFI cache entry", t => {
  const root = mkdtempSync(tmpdir() + "/openlepus build | cache-");
  t.after(() => rmSync(root, {recursive:true, force:true}));
  const run = (tool, ...args) => spawnSync("moon", ["run", "tools/" + tool + ".mbtx", "--", ...args], {
    env: {...process.env, OPENLEPUS_BUILD_DIR:relative(process.cwd(), root)},
    encoding:"utf8", timeout:30000,
  });
  for (const [tool, target] of [["arm64", "guest"], ["service-probe", "rescue"]]) {
    const preview = run(tool, "--preview", target);
    assert.equal(preview.status, 0, preview.stderr);
    assert(!preview.stdout.includes("openlepus build"));
  }
  assert.notEqual(run("efi", "http", root + "/absent.fd").status, 0);
  assert.deepEqual(readdirSync(root), []);
  mkdirSync(root + "/efi");
  const archive = root + "/efi/headers.deb";
  writeFileSync(archive, "corrupt");
  const build = run("efi", "loader");
  assert.notEqual(build.status, 0);
  assert(build.stderr.includes("Checksum failed for " + archive), build.stderr);
  assert.match(build.stderr, /Verify source exited with status 1/);
  assert.deepEqual(readdirSync(root + "/efi"), ["headers.deb"]);
});

test("each build makes a private offline setup card without logging its contents", t => {
  const dir = mkdtempSync(tmpdir() + "/openlepus cards-");
  t.after(() => rmSync(dir, {recursive:true, force:true}));
  const result = spawnSync("bash", ["-euxc", `
    . tools/lib/device-identity.sh
    provision_device "$1/first" U-Boot
    provision_device "$1/second" U-Boot
  `, "test", dir], {encoding:"utf8", timeout:5000});
  assert.equal(result.status, 0);
  const log = result.stdout + result.stderr;
  const cards = ["first","second"].map(name => {
    const path = dir + "/" + name;
    const card = setupCard(path);
    const html = readFileSync(path + "/setup.html", "utf8");
    assert.equal(statSync(path + "/setup.html").mode & 0o777, 0o600);
    assert(html.includes('lang="zh-CN"') && html.includes('lang="en"'));
    assert(!/<script|<form|src=/i.test(html));
    assert(card.lan === "https://10.42.0.1:443/" && card.loopback === "https://127.0.0.1:9443/");
    assert(card.username === "admin" && /^[a-f0-9]{48}$/.test(card.password));
    for (const field of [card.password, card.fingerprint, card.device]) assert(!log.includes(field));
    return card;
  });
  for (const field of ["password","fingerprint","device"]) assert(cards[0][field] !== cards[1][field]);
});

test("a failed factory replacement leaves the previous disk and card together", t => {
  const dir = mkdtempSync(tmpdir() + "/openlepus publish-");
  t.after(() => rmSync(dir, {recursive:true, force:true}));
  mkdirSync(dir + "/stage");
  for (const name of ["admin", "factory.img", "provision"]) {
    writeFileSync(dir + "/" + name, "old");
    writeFileSync(dir + "/stage/" + name, "new");
  }
  const result = spawnSync("bash", ["-euc", `
    . tools/lib/publish.sh
    mv() {
      if [[ $2 == */stage/factory.img ]]; then return 3; fi
      command mv "$@"
    }
    publish_outputs "$1/stage" "$1" admin factory.img provision
  `, "test", dir], {encoding:"utf8", timeout:3000});
  assert.equal(result.status, 3);
  for (const name of ["admin", "factory.img", "provision"]) {
    assert.equal(readFileSync(dir + "/" + name, "utf8"), "old");
  }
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
    const result = spawnSync("tools/rescue.sh", args, {
      env: {...process.env, OPENLEPUS_BUILD_DIR:dir, OPENLEPUS_RESCUE_PROBE:probe,
        OPENLEPUS_RESCUE_METRICS:metrics, OPENLEPUS_RESCUE_DHCP:dhcp,
        OPENLEPUS_RESCUE_DNS:dns},
      encoding:"utf8", timeout:3000,
    });
    assert.equal(result.status, 2, result.stderr);
    assert.deepEqual(readdirSync(dir), []);
  }
});

test("ARM64 compilation keeps its target when moonc uses a response file", t => {
  const dir = mkdtempSync(tmpdir() + "/openlepus compiler-");
  t.after(() => rmSync(dir, { recursive:true, force:true }));
  writeFileSync(dir + "/moonc", '#!/bin/sh\nprintf "%s\\n" "$@"\n', {mode:0o700});
  const response = dir + "/large invocation.rsp";
  const target = ["-llvm-target", "aarch64-unknown-linux-musl", "-llvm-opt", "2"];
  for (const command of ["link-core", "build-package"]) {
    const direct = [command, "-o", "object path"];
    const contents = direct.join("\n") + "\n";
    writeFileSync(response, contents);
    for (const args of [direct, ["-rsp-file", response]]) {
      const result = spawnSync("tools/arm64-moonc.sh", args, {
        env:{PATH:dir + ":" + process.env.PATH}, encoding:"utf8", timeout:3000,
      });
      assert.equal(result.status, 0, result.stderr);
      const expected = command === "link-core" ? [...args, ...target] : args;
      assert.deepEqual(result.stdout.trimEnd().split("\n"), expected);
      assert.equal(readFileSync(response, "utf8"), contents);
    }
  }
});

test("ARM64 links use the target builtins after musl and leave compile-only calls alone", t => {
  const root = mkdtempSync(tmpdir() + "/openlepus sysroot-");
  t.after(() => rmSync(root, {recursive:true, force:true}));
  writeFileSync(root + "/clang", '#!/bin/sh\nprintf "%s\\n" "$@"\n', {mode:0o700});
  function driver(...args) {
    const result = spawnSync("tools/arm64cc.sh", args, {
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

test("only U-Boot C compilation can enter the shared object cache", t => {
  const root = mkdtempSync(tmpdir() + "/openlepus-cc-");
  t.after(() => rmSync(root, { recursive: true, force: true }));
  for (const command of ["ccache", "clang"]) {
    writeFileSync(root + "/" + command, '#!/bin/sh\necho "' + command + ' $@"\n', { mode: 0o700 });
  }
  const cases = [
    ["-c cmd/bootefi.c -o cmd/bootefi.o", true],
    ["-c cmd/openlepus_rescue.S", false],
    ["-c cmd/rescue-snp.efi", false],
    ["-E cmd/bootefi.c", false],
    ["-dumpmachine", false],
    ["-o u-boot cmd/bootefi.o", false],
  ];
  writeFileSync(root + "/Makefile", "all:\n" +
    cases.map(([args]) => "\t$(CC) " + args + "\n").join(""));
  for (const cache of ["", root + "/cache"]) {
    const result = spawnSync("bash", ["-euc",
      '. tools/lib/uboot.sh; cd "$1"; uboot_make', "test", root], {
      env: { PATH: root + ":" + process.env.PATH, OPENLEPUS_UBOOT_CCACHE: cache },
      encoding: "utf8", timeout: 3000,
    });
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(result.stdout.trim().split("\n"), cases.map(([args, cached]) =>
      (cache && cached ? "ccache " : "") + "clang --target=aarch64-linux-gnu -mno-outline-atomics " + args));
  }
});

test("the guest launcher rejects invalid arguments before starting QEMU", () => {
  for (const args of [["1023"], ["65536"], ["0x401"], ["8787", "127"],
    ["8787", "4097"], ["8787", ""], ["8787", "512", "extra"]]) {
    const result = spawnSync("tools/virt.sh", args, { encoding: "utf8", timeout: 3000 });
    assert.equal(result.status, 2);
    assert.match(result.stderr, /Usage: tools\/virt\.sh/);
  }
});

test("downloads publish only verified bytes and recheck cache hits without the network", t => {
  const root = mkdtempSync(tmpdir() + "/openlepus-tools-");
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const source = root + "/local source";
  const cached = root + "/cached file";
  const contents = "fixture\n";
  const digest = createHash("sha256").update(contents).digest("hex");
  const run = () => spawnSync("tools/lib/download.sh",
    [cached, digest, pathToFileURL(source).href], { encoding: "utf8", timeout: 3000 });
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
