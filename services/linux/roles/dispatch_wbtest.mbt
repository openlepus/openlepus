///|
test "the trusted manifest is one exact, newline-terminated layout" {
  assert_eq(parse_layout(b"separate\n"), Some(Separate))
  assert_eq(parse_layout(b"family\n"), Some(Family))
  assert_eq(parse_layout(b"single\n"), Some(Single))
  assert_eq(parse_layout(b"separate-init\n"), Some(SeparateInit))
  assert_eq(parse_layout(b"family-init\n"), Some(FamilyInit))
  assert_eq(parse_layout(b"single-init\n"), Some(SingleInit))
  assert_eq(parse_layout(b"single-lan\n"), Some(NativeLan))
  assert_eq(parse_layout(b"board\n"), Some(Board))
  assert_eq(parse_layout(b"installed\n"), Some(Installed))
  for
    line in [
      b"", b"family", b"family\n\n", b"separate\nx", b"family\x00\n", b"other\n",
      b"single-init", b"single-init-init\n", b"separate-init\nx", b"-init\n",
    ] {
    assert_eq(parse_layout(line), None)
  }
}

///|
test "installed role admission requires its matching complete system context" {
  let env = router_env()
  env["OPENLEPUS_SERVICES"] = "native"
  env["OPENLEPUS_LAN"] = "eth0"
  let get = key => env.get(key)
  let roles : Array[Role] = [Network, Manager, Dhcp, Dns, Ntp]
  let select = layout => {
    select_entry(
      roles,
      ["/sbin/network"],
      get,
      () => Some(layout),
      provider=true,
    )
  }
  assert_eq(select(Installed), None)
  for slot in ["A", "B"] {
    for medium in [None, Some("uboot")] {
      for trial in ["0", "1"] {
        env["OPENLEPUS_SLOT"] = slot
        env["OPENLEPUS_TRY"] = trial
        if medium is Some(value) {
          env["OPENLEPUS_BOOT"] = value
        }
        let expected = Service(Installed.spec(Network))
        assert_eq(select(Installed), Some((Installed, expected)))
        assert_eq(select(Board), None)
        env.remove("OPENLEPUS_BOOT")
      }
    }
  }
  env["OPENLEPUS_SLOT"] = "R"
  env["OPENLEPUS_TRY"] = "0"
  assert_true(select(Installed) is Some(_))
  assert_eq(select(Board), None)
  env["OPENLEPUS_TRY"] = "1"
  assert_eq(select(Installed), None)
  env["OPENLEPUS_SLOT"] = "A"
  env["OPENLEPUS_TRY"] = "0"
  let worker = [
    "/sbin/dhcpd", "--pid-file=/run/dhcp.pid", "eth0", "10.42.0.1", "255.255.255.0",
    "10.42.0.100", "10.42.0.150",
  ]
  let expected = Service({ ..Installed.spec(Dhcp), uid: 0, gid: 0, })
  assert_eq(
    select_entry(roles, worker, get, () => Some(Installed), provider=true),
    Some((Installed, expected)),
  )
  assert_eq(
    select_entry(roles, worker, get, () => Some(Board), provider=true),
    None,
  )
  for profile in ["dhcp", "dns"] {
    env["OPENLEPUS_SERVICES"] = profile
    assert_eq(select(Installed), None)
    assert_eq(
      select_entry(roles, worker, get, () => Some(Installed), provider=true),
      None,
    )
  }
  env["OPENLEPUS_SERVICES"] = "native"
  env["OPENLEPUS_LAN"] = "eth2"
  env["OPENLEPUS_WAN"] = "eth1"
  let extended = [
    "/sbin/dhcpd", "--pid-file=/run/dhcp.pid", "eth2", "10.42.0.1", "255.255.255.0",
    "10.42.0.100", "10.42.0.150",
  ]
  assert_eq(
    select_entry(roles, extended, get, () => Some(Installed), provider=true),
    Some((Installed, expected)),
  )
  env.remove("OPENLEPUS_SLOT")
  env.remove("OPENLEPUS_TRY")
  assert_eq(
    select_entry(roles, extended, get, () => Some(Board), provider=true),
    None,
  )
  env["OPENLEPUS_SLOT"] = "A"
  env["OPENLEPUS_TRY"] = "0"
  env["OPENLEPUS_BOOT"] = "efi"
  assert_eq(select(Installed), None)
  env.remove("OPENLEPUS_BOOT")
  env.remove("OPENLEPUS_TRY")
  assert_eq(select(Installed), None)
  assert_true(
    parent_matches(
      Installed,
      Service(Installed.spec(Dhcp)),
      42,
      "/sbin/network\u0000",
    ),
  )
  assert_false(parent_matches(Installed, Service(Installed.spec(Dhcp)), 1, ""))
}

///|
test "board role paths select candidates but never replace trusted admission" {
  let env = router_env()
  env["OPENLEPUS_SERVICES"] = "native"
  env["OPENLEPUS_LAN"] = "eth0"
  let get = key => env.get(key)
  let roles : Array[Role] = [Network, Manager, Dhcp, Dns, Ntp]
  let select = args => {
    select_entry(roles, args, get, () => Some(Board), provider=true)
  }
  for role in [Network, Manager] {
    let path = Board.spec(role).executable
    assert_eq(select([path]), Some((Board, Service(Board.spec(role)))))
    for profile in ["dhcp", "dns"] {
      env["OPENLEPUS_SERVICES"] = profile
      assert_eq(select([path]), None)
    }
    env["OPENLEPUS_SERVICES"] = "native"
    assert_eq(select([path, role.argument()]), None)
    assert_eq(dispatch(Board, roles, [path], get), None)
    assert_eq(
      select_entry([], [path], get, () => Some(Board), provider=true),
      None,
    )
    assert_eq(
      select_entry(roles, [path], get, () => Some(Single), provider=true),
      None,
    )
  }
  let worker = [
    "/sbin/dhcpd", "--pid-file=/run/dhcp.pid", "eth0", "10.42.0.1", "255.255.255.0",
    "10.42.0.100", "10.42.0.150",
  ]
  let expected = Service({ ..Board.spec(Dhcp), uid: 0, gid: 0, })
  assert_eq(select(worker), Some((Board, expected)))
  assert_eq(select(worker + ["extra"]), None)
  assert_eq(select(["/sbin/network", "dhcpd", ..worker[1:]]), None)
  assert_true(parent_matches(Board, expected, 42, "/sbin/network\u0000"))
  assert_false(
    parent_matches(Board, expected, 42, "/sbin/network\u0000network\u0000"),
  )
  assert_false(parent_matches(Board, expected, 1, ""))
  for marker in ["OPENLEPUS_WAN_CLIENT_ID", "OPENLEPUS_WAN_INTERFACE"] {
    env[marker] = "partial"
    assert_eq(select(worker), None)
    assert_eq(select(["/sbin/network"]), None)
    env.remove(marker)
  }
  env["OPENLEPUS_WAN_CLIENT_ID"] = "client"
  env["OPENLEPUS_WAN_INTERFACE"] = "eth1"
  env["interface"] = "eth1"
  assert_eq(select(["/sbin/network", "bound"]), None)
  assert_eq(select(["/sbin/dhcpd", "bound"]), None)
  assert_eq(select(worker), None)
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
      [path, "dhcp"],
      [path, "dns"],
      [path, "httpd"],
      [path, "dnsd", "extra"],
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
        (Family | FamilyInit, Network | Dhcp | Dns | Ntp) =>
          [Network, Dhcp, Dns]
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
          Network | Manager | Ntp => 0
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
          [path, "dhcpd\u0000dnsd"],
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
    path, "dhcpd", pid, "eth0", "10.42.0.1", "255.255.255.0", "10.42.0.100", "10.42.0.150",
  ]
  let read = () => Some(Layout::Single)
  let provider = args => select_entry(allowed, args, get, read, provider=true)
  // A complete, well-formed firmware tuple is still outside this direct
  // image's admission policy; parsing does not authorize a service.
  for medium in [None, Some("uboot")] {
    env["OPENLEPUS_SLOT"] = "A"
    env["OPENLEPUS_TRY"] = "1"
    if medium is Some(value) {
      env["OPENLEPUS_BOOT"] = value
    }
    assert_eq(provider(worker), None)
    env.remove("OPENLEPUS_SLOT")
    env.remove("OPENLEPUS_TRY")
    env.remove("OPENLEPUS_BOOT")
  }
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
  assert_eq(dispatch(Single, allowed, [path, "dhcpd"], get), None)
  assert_eq(select_entry([Dns], [path, "dnsd"], get, read, provider=true), None)
  for
    args in [
      [path, "dhcpd"],
      [path, "network", "extra"],
      [path, "manager", "extra"],
      worker[:7].to_owned(),
      worker + ["extra"],
    ] {
    assert_eq(provider(args), None)
  }
  for
    (i, value) in [
      (0, "/usr/sbin/lepus-dhcpd"),
      (1, "manager"),
      (1, "network"),
      (1, "dnsd"),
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
  for arg in ["manager", "dhcpd", "dnsd", "bound"] {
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
    dispatch(Single, allowed, [path, "dhcpd"], get),
    Some(Service(Single.spec(Dhcp))),
  )
}

///|
test "shared profiles admit only the selected wired workers under their controller" {
  let env = router_env()
  let get = key => env.get(key)
  let path = Single.spec(Network).executable
  let roles : Array[Role] = [Network, Manager, Dhcp, Dns]
  let provider = args => {
    select_entry(roles, args, get, () => Some(Single), provider=true)
  }
  for
    (lan, wan) in [
      ("eth0", "eth1"),
      ("eth1", "eth0"),
      ("lan0", "wan"),
      ("br-lan", "wan"),
    ] {
    env["OPENLEPUS_LAN"] = lan
    env["OPENLEPUS_WAN"] = wan
    let dhcp = [
      path, "dhcpd", "--pid-file=/run/dhcp.pid", lan, "10.42.0.1", "255.255.255.0",
      "10.42.0.100", "10.42.0.150",
    ]
    let dns = [
      path, "dnsd", "--pid-file=/run/dns.pid", lan, "10.42.0.1", "board", "lease",
      wan,
    ]
    let fixed = dns.copy()
    fixed[6] = "192.0.2.1"
    for profile in ["dhcp", "dns", "native"] {
      env["OPENLEPUS_SERVICES"] = profile
      for role in [Network, Manager] {
        let args = [path, role.argument()]
        assert_eq(provider(args), Some((Single, Service(Single.spec(role)))))
        assert_eq(dispatch(Single, roles, args, get), None)
      }
      for (role, args) in [(Dhcp, dhcp), (Dns, dns), (Dns, fixed)] {
        let entry = Service({ ..Single.spec(role), uid: 0, gid: 0, })
        let enabled = profile == "native" ||
          profile == (if role == Dhcp { "dhcp" } else { "dns" })
        assert_eq(
          provider(args),
          if enabled {
            Some((Single, entry))
          } else {
            None
          },
        )
        assert_eq(provider([path, role.argument()]), None)
        assert_eq(dispatch(Single, roles, args, get), None)
        assert_eq(
          select_entry(roles, args, get, () => Some(SingleInit), provider=true),
          None,
        )
        assert_true(
          parent_matches(Single, entry, 41, path + "\u0000network\u0000"),
        )
        assert_false(
          parent_matches(Single, entry, 41, path + "\u0000manager\u0000"),
        )
        assert_false(parent_matches(Single, entry, 1, ""))
      }
    }
    env["OPENLEPUS_WAN"] = if wan == "wan" { "eth1" } else { "wan" }
    assert_eq(provider(dhcp), None)
    assert_eq(provider(dns), None)
  }
}

///|
test "wired DNS rejects lab and radio roles and mismatched arguments" {
  let env = router_env()
  env["OPENLEPUS_SERVICES"] = "native"
  env["OPENLEPUS_LAN"] = "eth0"
  let path = Single.spec(Network).executable
  let dns = [
    path, "dnsd", "--pid-file=/run/dns.pid", "eth0", "10.42.0.1", "board", "lease",
    "eth1",
  ]
  let get = key => env.get(key)
  let read = () => Some(Layout::Single)
  let provider = args => {
    select_entry([Network, Manager, Dhcp, Dns], args, get, read, provider=true)
  }
  assert_eq(
    select_entry([Network, Manager, Dhcp], dns, get, read, provider=true),
    None,
  )
  assert_eq(provider(dns[:7].to_owned()), None)
  assert_eq(provider(dns + ["extra"]), None)
  for
    (i, value) in [
      (0, "/usr/sbin/lepus-dnsd"),
      (1, "manager"),
      (1, "dhcpd"),
      (2, "--pid-file=/run/dhcp.pid"),
      (3, "eth1"),
      (3, "wlan0"),
      (4, "10.42.0.256"),
      (4, "10.42.0.01"),
      (5, "lab"),
      (6, "local"),
      (6, "resolver.test"),
      (6, "192.0.2"),
      (6, "192.0.2.1:53"),
      (7, "eth0"),
      (7, "-"),
    ] {
    let invalid = dns.copy()
    invalid[i] = value
    assert_eq(provider(invalid), None)
  }
  env["OPENLEPUS_LAN"] = "wlan0"
  assert_eq(
    provider([
      path, "dnsd", "--pid-file=/run/wlan.pid", "wlan0", "10.43.0.1", "lab", "local",
      "-",
    ]),
    None,
  )
}

///|
test "provider rejects retired WAN markers before opening a layout" {
  let env = router_env()
  env["OPENLEPUS_SERVICES"] = "native"
  env["OPENLEPUS_LAN"] = "eth0"
  let roles : Array[Role] = [Network, Manager, Dhcp, Dns, Ntp]
  let mut opened = 0
  let select = args => {
    select_entry(
      roles,
      args,
      key => env.get(key),
      () => {
        opened += 1
        Some(Board)
      },
      provider=true,
    )
  }
  for marker in ["OPENLEPUS_WAN_CLIENT_ID", "OPENLEPUS_WAN_INTERFACE"] {
    env[marker] = "retired"
    for args in [["/sbin/network"], ["/sbin/network", "bound"], ["/sbin/dhcpd"]] {
      assert_eq(select(args), None)
    }
  }
  assert_eq(opened, 0)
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
test "retired WAN markers cannot select any fixture service" {
  let allowed : Array[Role] = [Network, Dhcp, Dns]
  for layout in [Separate, Family, Single, SeparateInit, FamilyInit, SingleInit] {
    let path = layout.spec(Network).executable
    let env = router_env()
    let get = key => env.get(key)
    for marker in ["OPENLEPUS_WAN_CLIENT_ID", "OPENLEPUS_WAN_INTERFACE"] {
      env[marker] = "retired"
      for arg in ["network", "bound", "renew", "nak", "deconfig", "leasefail"] {
        assert_eq(dispatch(layout, allowed, [path, arg], get), None)
      }
    }
  }
}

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
  defer ignore(@linux.close_fd(other))
  assert_eq(@linux.close_fd(first), 0)
  let replacement = acquire(owner)
  guard replacement >= 0 else { fail("takeover failed") }
  defer ignore(@linux.close_fd(replacement))
  assert_true(acquire(owner) < 0)
}

///|
test "the clock owner is a provider worker with an explicit serve flag" {
  let env = router_env()
  env["OPENLEPUS_SERVICES"] = "native"
  env["OPENLEPUS_LAN"] = "eth0"
  let path = Single.spec(Network).executable
  let ntp = [path, "ntpd", "--pid-file=/run/ntp.pid", "10.42.0.1", "-"]
  let get = key => env.get(key)
  let read = () => Some(Layout::Single)
  let provider = args => {
    select_entry(
      [Network, Manager, Dhcp, Dns, Ntp],
      args,
      get,
      read,
      provider=true,
    )
  }
  assert_eq(
    provider(ntp),
    Some((Single, Service({ ..Single.spec(Ntp), uid: 0, gid: 0, }))),
  )
  assert_eq(
    provider([path, "ntpd", "--pid-file=/run/ntp.pid", "10.42.0.1", "lan"]),
    None,
  )
  // The fixture allowlist never admits the clock owner.
  assert_eq(dispatch(Single, [Network, Manager, Dhcp, Dns], ntp, get), None)
  for
    (i, value) in [
      (1, "dnsd"),
      (2, "--pid-file=/run/dns.pid"),
      (3, "10.42.0.256"),
      (3, "10.42.0.01"),
      (4, "serve"),
      (4, ""),
    ] {
    let invalid = ntp.copy()
    invalid[i] = value
    assert_eq(provider(invalid), None)
  }
  assert_eq(provider(ntp + ["extra"]), None)
  assert_true(
    parent_matches(
      Single,
      Service(Single.spec(Ntp)),
      41,
      path + "\u0000network\u0000",
    ),
  )
  assert_false(parent_matches(Single, Service(Single.spec(Ntp)), 1, ""))
}

///|
test "boot context must match the trusted layout" {
  for layout in [None, Some(Layout::Board), Some(Single)] {
    assert_eq(boot_context(layout, None, None, None), Some(Direct))
    assert_eq(boot_context(layout, None, Some("uboot"), None), None)
    assert_eq(boot_context(layout, Some("A"), None, Some("0")), None)
  }
  let installed = Some(Layout::Installed)
  for slot in ["A", "B"] {
    for medium in [None, Some("uboot")] {
      for trial in ["0", "1"] {
        assert_true(
          boot_context(installed, Some(slot), medium, Some(trial)) is Some(_),
        )
      }
    }
  }
  assert_eq(boot_context(installed, Some("R"), None, Some("1")), None)
  assert_eq(boot_context(installed, Some("R"), Some("uboot"), Some("0")), None)
  assert_eq(boot_context(installed, Some("A"), Some("efi"), Some("1")), None)
  assert_eq(boot_context(installed, None, None, None), None)
  assert_eq(
    boot_context(installed, Some("B"), Some("uboot"), Some("1")),
    Some(Installed(UBoot, B, true)),
  )
  assert_eq(
    boot_context(installed, Some("R"), None, Some("0")),
    Some(EfiRecovery),
  )
  assert_eq(boot_context(installed, Some("A"), None, None), None)
}

///|
test "executable identity requires the exact root-owned path and protected mode" {
  let path = b"/init\x00"
  assert_true(trusted_image(path, b"/init", 0U, 0o100755U))
  assert_false(trusted_image(path, b"/init (deleted)", 0U, 0o755U))
  assert_false(trusted_image(path, b"/ini", 0U, 0o755U))
  assert_false(trusted_image(path, b"/init", 1U, 0o755U))
  for mode in [0o775U, 0o757U] {
    assert_false(trusted_image(path, b"/init", 0U, mode))
  }
}

///|
test "only the native LAN pilot admits a no-argument provider under init" {
  let env = router_env()
  env["OPENLEPUS_SERVICES"] = "native"
  env["OPENLEPUS_LAN"] = "eth0"
  let raw = ["/sbin/lepus", "dhcpd"]
  fn select(layout : Layout, args : Array[String]) -> (Layout, Entry)? {
    select_entry(
      [Dhcp, Dns, Ntp],
      args,
      k => env.get(k),
      () => Some(layout),
      provider=true,
    )
  }
  for raw in [raw, ["/sbin/lepus", "dnsd"], ["/sbin/lepus", "ntpd"]] {
    guard select(NativeLan, raw) is Some((NativeLan, entry)) else {
      fail("expected supervised listener")
    }
    assert_true(parent_matches(NativeLan, entry, 1, ""))
    assert_false(
      parent_matches(NativeLan, entry, 42, "/sbin/lepus\u0000network\u0000"),
    )
    for layout in [Single, SingleInit, Board, Installed] {
      assert_eq(select(layout, raw), None)
    }
  }
  assert_eq(
    select(
      NativeLan,
      [
        ..raw, "--pid-file=/run/dhcp.pid", "eth0", "10.42.0.1", "255.255.255.0",
        "10.42.0.20", "10.42.0.150",
      ],
    ),
    None,
  )
  env["OPENLEPUS_LAN"] = "eth1"
  assert_eq(select(NativeLan, raw), None)
  env["OPENLEPUS_LAN"] = "eth0"
  env["OPENLEPUS_SERVICES"] = "dhcp"
  assert_eq(select(NativeLan, raw), None)
}
