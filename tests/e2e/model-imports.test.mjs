import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { buildPath } from "./artifacts.mjs";

// Use the source edges from moon check. moon tree omits Core, including
// async, so it cannot detect an accidental runtime dependency here.
const model = "openlepus/model";
const core = new Set(["builtin", "prelude", "buffer", "encoding/utf8", "json", "string"]
  .map(name => "moonbitlang/core/" + name));
const netlink = new Set(["route", "tracker", "wire"].map(name => "Magic486/moonnetlink/" + name));

function checkImports(packages) {
  const paths = new Map(packages.map(pkg => [pkg.rel ? pkg.root + "/" + pkg.rel : pkg.root, pkg]));
  const decisions = new Set([...paths.keys()].filter(path =>
    (path === model || path.startsWith(model + "/")) &&
    path !== model + "/ui" && !path.startsWith(model + "/ui/")));
  for (const path of [model, model + "/service", model + "/rescue"]) assert(decisions.has(path), path);
  const reachable = new Set(decisions);
  for (const from of reachable) {
    const pkg = paths.get(from);
    assert(pkg, from);
    if (decisions.has(from)) {
      for (const target of ["LLVM", "WasmGC"]) {
        assert(pkg["supported-targets"].includes(target), from + " requires " + target);
      }
    }
    for (const {path} of pkg.deps) {
      if (core.has(path) || decisions.has(path)) continue;
      if ((from === model + "/netlink" || netlink.has(from)) && netlink.has(path)) {
        reachable.add(path);
        continue;
      }
      assert.fail(`unexpected portable dependency: ${from} -> ${path}`);
    }
  }
}

for (const target of ["llvm", "wasm-gc"]) {
  test(`${target} model decisions stay independent of adapters and presentation`, () => {
    const graph = JSON.parse(readFileSync(buildPath(target, "debug/check/packages.json"), "utf8"));
    assert.equal(graph.backend, target);
    checkImports(graph.packages);
  });
}
