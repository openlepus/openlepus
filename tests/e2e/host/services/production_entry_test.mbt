///|
async test "production binary rejects maintenance entry names even when argv zero is forged" {
  for
    (name, args) in [("/bin/lsh", []), ("-lsh", []), ("/sbin/lepus", ["shell"])] {
    ignore(entry(name, args, 64))
  }
}

///|
async test "service names alone do not grant a role" {
  for
    role in [
      "network", "manager", "httpd", "dhcpd", "dnsd", "ntpd", "lab", "family", "single",
      "fixture", "unknown",
    ] {
    ignore(entry("/sbin/" + role, [], 64))
  }
}

///|
async test "retired WAN callbacks cannot select a service in production" {
  let vars = [
    "OPENLEPUS_WAN_CLIENT_ID=01525400000101", "OPENLEPUS_WAN_INTERFACE=eth1", "OPENLEPUS_WAN=eth1",
    "OPENLEPUS_LAN=eth0", "OPENLEPUS_ROLE=router", "OPENLEPUS_SERVICES=native", "interface=eth1",
  ]
  for
    (name, args) in [
      ("/sbin/network", ["bound"]),
      ("/sbin/lepus", ["renew"]),
      ("/sbin/dhcpd", []),
    ] {
    let out = entry(name, args, 64, vars~)
    assert_false(out.contains("openlepus-wan") || out.contains("routing ready"))
  }
}

///|
async test "production rejects undeclared links and prefixed diagnostics" {
  let file = binary("providers_production")
  let dir = @process.run(
      "mktemp",
      ["-d", file + ".entry.XXXXXXXX"],
      stdout=Collect,
      accepted_exit_code=c => c == 0,
    )
    .stdout_text()
    .trim()
    .to_owned()
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  for name in ["help", "version", "uptime", "status", "lsh", "unknown"] {
    let link = dir + "/" + name
    ignore(@process.run("ln", [file, link], accepted_exit_code=c => c == 0))
    assert_eq(entry(link, [], 64, file=link), "")
    for prefix in ["/sbin/lepus", "lepus", "unknown"] {
      assert_eq(entry(prefix, [name], 64), "")
    }
  }
}

///|
async test "only explicit diagnostic profiles accept legacy prefixes" {
  for profile in ["providers_serial", "providers", "providers_development"] {
    for name in ["uptime", "help", "version"] {
      ignore(entry("/sbin/lepus", [name], 0, profile~))
      ignore(
        entry(
          "/bin/" + name,
          [],
          if profile == "providers_serial" {
            64
          } else {
            0
          },
          profile~,
        ),
      )
      ignore(entry("unknown", [name], 64, profile~))
      ignore(entry("lepus", [name, "extra"], 64, profile~))
      for marker in retired {
        ignore(entry("lepus", [name], 64, profile~, vars=[marker + "=partial"]))
      }
    }
    if profile == "providers_serial" {
      ignore(entry("/bin/lsh", [], 64, profile~))
    }
  }
}

///|
async test "each entry links only its own service and shell catalogs" {
  let raw = @process.run(
    "moon",
    ["-C", "apps/network", "tree", "--package", "--target", "llvm", "--json"],
    cwd=@lab.root,
    stdout=Collect,
    accepted_exit_code=c => c == 0,
  ).stdout_text()
  guard @json.parse(raw)
    is { "status": "success", "nodes": Array(nodes), "edges": Array(edges), .. } else {
    fail("missing package tree")
  }
  let paths = nodes.map(n => {
    guard n is { "module": String(root), "rel": String(rel), .. } else {
      fail("invalid tree node")
    }
    root + "/" + rel
  })
  let links = Array::makei(paths.length(), _ => Array(capacity=0))
  for edge in edges {
    guard edge
      is {
        "from": Number(a, ..),
        "to": Number(b, ..),
        "kinds": Array(kinds),
        ..
      } else {
      fail("invalid import edge")
    }
    if kinds.contains("source") {
      links[a.to_int()].push(b.to_int())
    }
  }
  for
    (profile, catalog, shell) in [
      ("providers_production", "production", ""),
      ("providers_serial", "production", ""),
      ("providers", "maintenance", "commands"),
      ("providers_development", "development", "commands_development"),
    ] {
    guard paths.search("openlepus/network/" + profile) is Some(i) else {
      fail(profile)
    }
    let pending = [i]
    let seen : Map[String, Bool] = Map([])
    while pending.pop() is Some(k) {
      let path = paths[k]
      if !seen.contains(path) {
        seen[path] = true
        pending.append(links[k])
      }
    }
    for name in ["production", "maintenance", "development"] {
      assert_eq(
        seen.contains("openlepus/network/command_catalog/" + name),
        catalog == name,
      )
    }
    for name in ["commands", "commands_development"] {
      assert_eq(
        seen.contains("openlepus/services/shell/" + name),
        shell == name,
      )
    }
    assert_eq(seen.contains("openlepus/services/shell"), shell != "")
    assert_eq(
      seen.contains("openlepus/services/diagnostics"),
      profile != "providers_production",
    )
  }
}
