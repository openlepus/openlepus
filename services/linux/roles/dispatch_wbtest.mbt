///|
test "the trusted manifest is one exact, newline-terminated layout" {
  assert_eq(parse_layout(b"separate\n"), Some(Separate))
  assert_eq(parse_layout(b"family\n"), Some(Family))
  assert_eq(parse_layout(b"single\n"), Some(Single))
  assert_eq(parse_layout(b"separate-init\n"), Some(SeparateInit))
  assert_eq(parse_layout(b"family-init\n"), Some(FamilyInit))
  assert_eq(parse_layout(b"single-init\n"), Some(SingleInit))
  for
    line in [
      b"", b"family", b"family\n\n", b"separate\nx", b"family\x00\n", b"other\n",
      b"single-init", b"single-init-init\n", b"separate-init\nx", b"-init\n",
    ] {
    assert_eq(parse_layout(line), None)
  }
}

///|
fn router_env() -> Map[String, String] {
  { "OPENLEPUS_ROLE": "router", "OPENLEPUS_WAN": "eth1" }
}

///|
fn dispatch(
  layout : Layout,
  allowed : Array[Role],
  args : Array[String],
  get : (String) -> String?,
) -> Entry? {
  select_entry(allowed, args, get, () => Some(layout)).map(pair => pair.1)
}

///|
test "an invalid invocation opens no resources" {
  let env = router_env()
  let mut opened = 0
  let path = Family.spec(Network).executable
  let allowed : Array[Role] = [Network, Dhcp, Dns]
  for
    args in [
      [],
      [path],
      [path, "unknown"],
      [path, "manager"],
      [path, "dns", "extra"],
      [path, "renew"],
    ] {
    assert_eq(
      select_entry(allowed, args, key => env.get(key), () => {
        opened += 1
        Some(Family)
      }),
      None,
    )
  }
  assert_eq(opened, 0)
}

///|
test "one explicit role is required and neither argv nor a path can assign another role" {
  let env = router_env()
  let roles : Array[Role] = [Network, Manager, Dhcp, Dns]
  for layout in [Separate, Family, Single, SeparateInit, FamilyInit, SingleInit] {
    for role in roles {
      let spec = layout.spec(role)
      let allowed : Array[Role] = match (layout, role) {
        (Family | FamilyInit, Network | Dhcp | Dns) => [Network, Dhcp, Dns]
        (Single | SingleInit, _) => roles
        _ => [role]
      }
      let path = spec.executable
      let arg = role.argument()
      let args = [path, arg]
      let get = key => env.get(key)
      assert_eq(dispatch(layout, allowed, args, get), Some(Service(spec)))
      assert_eq(dispatch(layout, [], args, get), None)
      assert_true(spec.no_new_privs)
      assert_eq(spec.uid, spec.gid)
      assert_eq(
        spec.uid,
        match role {
          Network | Manager => 0
          Dhcp => 65532
          Dns => 65533
        },
      )
      for
        invalid in [
          [],
          [path],
          [path, ""],
          [path, arg, arg],
          [path, "other"],
          [arg, arg],
          ["/sbin/alias", arg],
          ["/network", arg],
          [path, "bound"],
          [path, "dhcp\u0000dns"],
        ] {
        assert_eq(dispatch(layout, allowed, invalid, get), None)
      }
      for other in roles {
        if !allowed.contains(other) {
          assert_eq(
            dispatch(layout, allowed, [path, other.argument()], get),
            None,
          )
        }
      }
      for name in ["OPENLEPUS_SLOT", "OPENLEPUS_BOOT", "OPENLEPUS_TRY"] {
        env[name] = "1"
        assert_eq(dispatch(layout, allowed, args, get), None)
        env.remove(name)
      }
    }
  }
}

///|
test "the wired provider is distinct from a fixture even in the same layout" {
  let env = router_env()
  env["OPENLEPUS_SERVICES"] = "dhcp"
  env["OPENLEPUS_LAN"] = "eth0"
  let get = key => env.get(key)
  let path = Single.spec(Network).executable
  let allowed : Array[Role] = [Network, Manager, Dhcp]
  let pid = "--pid-file=/run/dhcp.pid"
  let worker = [
    path, "dhcp", pid, "eth0", "10.42.0.1", "255.255.255.0", "10.42.0.100", "10.42.0.150",
  ]
  let read = () => Some(Layout::Single)
  let provider = args => select_entry(allowed, args, get, read, provider=true)
  for role in [Network, Manager, Dhcp] {
    let args = if role == Dhcp { worker } else { [path, role.argument()] }
    let spec = Single.spec(role)
    let expected = Service({ ..spec, uid: 0, gid: 0, })
    assert_eq(provider(args), Some((Single, expected)))
    assert_eq(select_entry([], args, get, read, provider=true), None)
    assert_eq(dispatch(Single, allowed, args, get), None)
    for layout in [Separate, Family, SeparateInit, FamilyInit, SingleInit] {
      assert_eq(
        select_entry(allowed, args, get, () => Some(layout), provider=true),
        None,
      )
    }
    for key in ["OPENLEPUS_SLOT", "OPENLEPUS_BOOT", "OPENLEPUS_TRY"] {
      env[key] = "1"
      assert_eq(provider(args), None)
      env.remove(key)
    }
  }
  assert_eq(dispatch(Single, allowed, [path, "dhcp"], get), None)
  assert_eq(select_entry([Dns], [path, "dns"], get, read, provider=true), None)
  for
    args in [
      [path, "dhcp"],
      [path, "network", "extra"],
      [path, "manager", "extra"],
      worker[:7].to_owned(),
      worker + ["extra"],
    ] {
    assert_eq(provider(args), None)
  }
  for
    (i, value) in [
      (0, "/usr/sbin/lepus-dhcp"),
      (1, "manager"),
      (1, "network"),
      (1, "dns"),
      (2, "--pid-file=/run/dns.pid"),
      (3, "eth1"),
      (3, "eth2"),
    ] {
    let invalid = worker.copy()
    invalid[i] = value
    assert_eq(provider(invalid), None)
  }
  env["OPENLEPUS_WAN"] = "eth0"
  assert_eq(provider(worker), None)
  env["OPENLEPUS_LAN"] = "eth1"
  worker[3] = "eth1"
  guard provider(worker) is Some((Single, entry)) else {
    fail("missing worker")
  }
  let owner = path + "\u0000network\u0000"
  assert_true(parent_matches(Single, entry, 23, owner))
  assert_false(parent_matches(Single, entry, 1, owner))
  assert_false(follow_controller(1))
  for arg in ["manager", "dhcp", "dns", "bound"] {
    assert_false(
      parent_matches(Single, entry, 23, path + "\u0000" + arg + "\u0000"),
    )
  }
  for option in ["combined", "split", "other"] {
    env["OPENLEPUS_SERVICES"] = option
    assert_eq(provider(worker), None)
    assert_eq(provider([path, "network"]), None)
  }
  env.remove("OPENLEPUS_SERVICES")
  assert_eq(provider(worker), None)
  assert_eq(dispatch(Single, allowed, worker, get), None)
  assert_eq(
    dispatch(Single, allowed, [path, "dhcp"], get),
    Some(Service(Single.spec(Dhcp))),
  )
}

///|
test "provider callbacks keep the WAN event channel separate from worker launch" {
  let env = router_env()
  env["OPENLEPUS_SERVICES"] = "dhcp"
  env["OPENLEPUS_LAN"] = "eth0"
  env["OPENLEPUS_WAN_CLIENT_ID"] = "01525400000101"
  let path = Single.spec(Network).executable
  let provider = args => {
    select_entry(
      [Network, Manager, Dhcp],
      args,
      key => env.get(key),
      () => Some(Single),
      provider=true,
    )
  }
  let worker = [
    path, "dhcp", "--pid-file=/run/dhcp.pid", "eth0", "10.42.0.1", "255.255.255.0",
    "10.42.0.100", "10.42.0.150",
  ]
  assert_eq(provider(worker), None)
  assert_eq(provider([path, "renew"]), None)
  env["OPENLEPUS_WAN_INTERFACE"] = "eth1"
  env["interface"] = "eth1"
  for event in ["bound", "renew", "nak", "deconfig", "leasefail"] {
    assert_eq(provider([path, event]), Some((Single, Callback(event))))
    assert_eq(provider([path, event, "extra"]), None)
  }
  assert_eq(provider(worker), None)
  assert_eq(provider([path, "network"]), None)
  assert_eq(provider([path, "manager"]), None)
  env["interface"] = "eth0"
  assert_eq(provider([path, "bound"]), None)
}

///|
test "parent policy and role paths vary independently" {
  for
    (control, direct) in [
      (Separate, SeparateInit),
      (Family, FamilyInit),
      (Single, SingleInit),
    ] {
    assert_false(control.direct_workers())
    assert_true(direct.direct_workers())
    for role in [Network, Manager, Dhcp, Dns] {
      let spec = control.spec(role)
      assert_eq({ ..spec, layout: direct, }, direct.spec(role))
      if control == Single {
        assert_eq(spec.executable, "/sbin/lepus")
      }
      let entry = Service(direct.spec(role))
      let owner = direct.spec(Network).executable + "\u0000network\u0000"
      assert_true(parent_matches(direct, entry, 1, ""))
      assert_false(parent_matches(direct, entry, 42, owner))
      if role is (Dhcp | Dns) {
        assert_false(parent_matches(control, Service(spec), 1, ""))
        assert_true(parent_matches(control, Service(spec), 42, owner))
      }
    }
  }
}

///|
test "family fixtures need the actual controller parent and cannot launch a sibling" {
  let controller = Family.spec(Network)
  let manager = Family.spec(Manager)
  assert_eq(controller.executable, "/sbin/lepus-net")
  assert_eq(manager.executable, "/sbin/lepus-system")
  for role in [Network, Manager, Dhcp, Dns] {
    assert_eq(Separate.spec(role).executable, "/sbin/lepus-" + role.argument())
  }
  for service in [Service(controller), Service(manager)] {
    assert_true(parent_matches(Family, service, 1, ""))
    assert_false(parent_matches(Family, service, 2, "/init\u0000"))
  }
  for worker in [Dhcp, Dns] {
    let fixture = Service(Family.spec(worker))
    let owner = "/sbin/lepus-net\u0000network\u0000"
    assert_true(parent_matches(Family, fixture, 41, owner))
    assert_false(parent_matches(Family, fixture, 1, owner))
    for
      wrong in [
        "",
        "/sbin/lepus-net\u0000dhcp\u0000",
        "/sbin/lepus-net\u0000bound\u0000",
        "/sbin/lepus-system\u0000network\u0000",
        owner + "extra\u0000",
      ] {
      assert_false(parent_matches(Family, fixture, 41, wrong))
    }
  }
}

///|
test "a WAN callback can never select a service or serve as a lab callback" {
  let allowed : Array[Role] = [Network, Dhcp, Dns]
  for layout in [Separate, Family, Single, SeparateInit, FamilyInit, SingleInit] {
    let path = layout.spec(Network).executable
    let command = [
      "/bin/busybox", "udhcpc", "-f", "-p", "/run/wan.pid", "-i", "eth1", "-s", path,
      "",
    ].join("\u0000")
    let env = router_env()
    let get = key => env.get(key)
    env["OPENLEPUS_WAN_CLIENT_ID"] = "01525400000101"
    assert_eq(dispatch(layout, allowed, [path, "network"], get), None)
    env["OPENLEPUS_WAN_INTERFACE"] = "eth1"
    env["interface"] = "eth1"
    for event in ["bound", "renew", "nak", "deconfig", "leasefail"] {
      let entry = Callback(event)
      assert_eq(dispatch(layout, allowed, [path, event], get), Some(entry))
      assert_true(parent_matches(layout, entry, 40, command))
      assert_false(parent_matches(layout, entry, 1, command))
      assert_false(
        parent_matches(layout, entry, 40, path + "\u0000network\u0000"),
      )
      assert_eq(dispatch(layout, [Dhcp], [path, event], get), None)
      assert_eq(dispatch(layout, allowed, ["/lab", event], get), None)
    }
    for invalid in ["network", "manager", "dhcp", "dns", "unknown"] {
      assert_eq(dispatch(layout, allowed, [path, invalid], get), None)
    }
    env["interface"] = "eth0"
    assert_eq(dispatch(layout, allowed, [path, "renew"], get), None)
    env.remove("OPENLEPUS_WAN_CLIENT_ID")
    assert_eq(dispatch(layout, allowed, [path, "dns"], get), None)
  }
}

///|
extern "C" fn close_lock(fd : Int32) -> Int32 = "close"

///|
async test "independent opens cannot claim a second owner until the previous descriptor closes" {
  let root = @fs.tmpdir(prefix="lepus-roles")
  defer @fs.remove(root, recursive=true)
  let owner = c_string(root + "/network.lock")
  let first = acquire(owner)
  guard first >= 0 else { fail("first lock failed") }
  let second = acquire(owner)
  assert_true(second < 0)
  let other = acquire(c_string(root + "/manager.lock"))
  guard other >= 0 else { fail("other lock failed") }
  defer ignore(close_lock(other))
  assert_eq(close_lock(first), 0)
  let replacement = acquire(owner)
  guard replacement >= 0 else { fail("takeover failed") }
  defer ignore(close_lock(replacement))
  assert_true(acquire(owner) < 0)
}
