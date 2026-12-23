///|
/// Use check's source graph, since moon tree excludes Core and async.
async fn portable(target : String) -> Unit {
  let raw = @fs.read_text(@lab.artifact(target + "/debug/check/packages.json"))
  guard @json.parse(raw)
    is { "backend": String(backend), "packages": Array(packages), .. } &&
    backend == target else {
    fail("incorrect backend")
  }
  let model = "openlepus/model"
  let audit = model + "/service/dhcp/verification"
  let proof = ["fmap", "fset", "integer"].map(p => "mizchi/veri/" + p)
  let netlink = ["route", "tracker", "wire"].map(p => {
    "Magic486/moonnetlink/" + p
  })
  let core = ["builtin", "prelude", "buffer", "encoding/utf8", "json", "string"].map(p => {
      "moonbitlang/core/" + p
    },
  )
  let paths : Map[String, Array[String]] = Map([])
  let decisions : Map[String, Bool] = Map([])
  for pkg in packages {
    guard pkg
      is { "root": String(root), "rel": String(rel), "deps": Array(deps), .. } else {
      fail("bad package record")
    }
    let name = if rel == "" { root } else { root + "/" + rel }
    paths[name] = deps.map(d => {
      guard d is { "path": String(path), .. } else { fail("bad dependency") }
      if name.has_prefix("openlepus/") && name != audit {
        assert_false(
          path == audit ||
          path == "mizchi/veri" ||
          path.has_prefix("mizchi/veri/"),
          msg=name + " imports " + path,
        )
      }
      path
    })
    if (name == model || name.has_prefix(model + "/")) &&
      name != model + "/ui" &&
      !name.has_prefix(model + "/ui/") {
      guard pkg is { "supported-targets": Array(targets), .. } else {
        fail(name)
      }
      assert_true(
        targets.contains("LLVM") && targets.contains("WasmGC"),
        msg=name,
      )
      decisions[name] = true
    }
  }
  for name in [model, model + "/service", model + "/rescue"] {
    assert_true(decisions.contains(name), msg=name)
  }
  let pending = decisions.keys().to_array()
  let seen : Map[String, Bool] = Map([])
  while pending.pop() is Some(src) {
    if seen.contains(src) {
      continue
    }
    seen[src] = true
    guard paths.get(src) is Some(deps) else { fail(src) }
    for dep in deps {
      if core.contains(dep) || decisions.contains(dep) {
        continue
      }
      guard (src == audit && dep == "mizchi/veri/fmap") ||
        (proof.contains(src) && proof.contains(dep)) ||
        (
          (src == model + "/netlink" || netlink.contains(src)) &&
          netlink.contains(dep)
        ) else {
        fail(src + " imports " + dep)
      }
      pending.push(dep)
    }
  }
}

///|
async test "llvm model decisions stay independent of adapters and presentation" {
  portable("llvm")
}

///|
async test "wasm-gc model decisions stay independent of adapters and presentation" {
  portable("wasm-gc")
}
