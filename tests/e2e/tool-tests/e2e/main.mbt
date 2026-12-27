///|
let usage =
  #|Usage: moon run tools/e2e.mbtx -- [--preview] [--timeout-ms N] SUITE [TEST_OPTIONS...]
  #|       moon run tools/e2e.mbtx -- [--preview] PROGRAM [ARGS...]
  #|Choose a registered suite or CI group. Build and select the target profile first.
  #|Use host-tools for the Native group or a single suite such as image-tools.
  #|Select MoonBit cases with --filter GLOB, for example image-tools --filter "sign *".

///|
fn cases(suite : String) -> Array[String] {
  match suite {
    "lease-pair" => ["lease-recovery", "reservation-lease"]
    "rescue-services" => ["rescue-dns", "rescue-name", "rescue-lease-recovery"]
    "guest-quick" => ["guest", "routing"]
    "entry" => ["production-entry", "maintenance-entry"]
    "dashboard-feed" => ["subscription", "dashboard"]
    "browser" => ["interface", "activity-ui", "reservation-ui", "static-ui"]
    "board" => ["bpi-r3", "bpi-r3-lan"]
    "leases" =>
      ["lease-recovery", "reservation-lease", "lease-events", "activity"]
    "installed" => ["firmware", "fallback"]
    "media" => [..cases("media-checks"), ..cases("media-writes")]
    "media-checks" => ["media-validation", "media-refusal"]
    "media-writes" => ["media-retry", "media-repair"]
    "dedicated-rescue" => ["rescue"]
    "reservations" => ["reservation-guest"]
    name => [name]
  }
}

///|
struct Plan {
  moon : Array[Array[String]]
}

///|
fn test_flags(options : ArrayView[String]) -> Array[String] raise {
  match options {
    [] => []
    ["--filter" | "-f", glob] => ["--filter", glob]
    [arg] if arg.has_prefix("--filter=") =>
      ["--filter", arg["--filter=".length():].to_owned()]
    [arg] if arg.has_prefix("--test-name-pattern=") => {
      let part = arg["--test-name-pattern=".length():]
      ["--filter", "*\{part}*"]
    }
    _ => fail("Use --filter GLOB for MoonBit cases")
  }
}

///|
fn host_test(targets : Array[String], flags : Array[String]) -> Array[String] {
  [
    "-C", "tests/e2e/host", "test", ..targets, "--target", "native", "--deny-warn",
    ..flags,
  ]
}

///|
fn plan(files : Array[String], options : ArrayView[String]) -> Plan raise {
  let moon = []
  for file in files {
    if file is ("interface" | "activity-ui" | "reservation-ui" | "static-ui") {
      if file == "static-ui" {
        let dir = @env.get_env_var("OPENLEPUS_BUILD_DIR").unwrap_or("_build")
        moon.push([
          "build", "apps/dashboard/switch", "--target", "wasm-gc", "--release", "--target-dir",
          dir, "--deny-warn",
        ])
        moon.push([
          "run",
          "--deny-warn",
          "apps/manager/switch_page",
          "--",
          dir + "/switch.html",
        ])
      }
      if moon.is_empty() {
        moon.push([
          "-C", "tests/e2e/browser", "build", "ui/probe", "--target", "js", "--deny-warn",
        ])
      }
      moon.push(
        [
          "-C",
          "tests/e2e/browser",
          "test",
          "ui/" + file.replace_all(old="-", new="_") + "_test.mbt",
          "--target",
          "js",
          "--deny-warn",
          ..test_flags(options),
        ],
      )
      continue
    }
    let file = if file == "reservation-guest" { "reservation-ui" } else { file }
    let package_name = match file {
      "reservation-ui" => Some("lan")
      "dhcpclient"
      | "dns-transport"
      | "dhcp-delivery"
      | "lan-reboot"
      | "dns-leases"
      | "lease-events"
      | "reservation-lease"
      | "lease-recovery"
      | "activity"
      | "lan-scope"
      | "dhcp"
      | "dns-forwarder"
      | "wired-https"
      | "forwarding"
      | "embedded-lan" => Some("lan")
      "rescue-dns"
      | "rescue-lease-recovery"
      | "rescue-name"
      | "rescue-dhcp"
      | "rescue"
      | "media-probe" => Some("rescue")
      "fallback"
      | "installed-maintenance"
      | "media-validation"
      | "media-refusal"
      | "media-retry"
      | "media-repair"
      | "setup" => Some("firmware")
      "production-entry"
      | "maintenance-entry"
      | "model-imports"
      | "netlink-mutation"
      | "service-probe"
      | "service-restart" => Some("services")
      _ => None
    }
    if package_name is Some(folder) {
      let file = if file == "media-validation" { "media" } else { file }
      let path = folder + "/" + file.replace_all(old="-", new="_") + "_test.mbt"
      moon.push(host_test([path], test_flags(options)))
      continue
    }
    if file == "subscription" {
      moon.push(
        [
          "-C",
          "tests/e2e/browser",
          "test",
          "routing/subscription_wbtest.mbt",
          "routing/response_wbtest.mbt",
          "--target",
          "js",
          "--deny-warn",
          ..test_flags(options),
        ],
      )
      continue
    }
    let targets = match file {
      "bpi-r3-lan" => ["bpi_r3/lan_test.mbt"]
      "bpi-r3-dashboard" => ["bpi_r3/dashboard_test.mbt"]
      "bpi-r3" => ["bpi_r3/dashboard_test.mbt", "bpi_r3/trace"]
      "guest" => ["guest/dashboard_test.mbt"]
      "guest-plan" => ["guest/plan_test.mbt"]
      "routing" | "storage" => ["routing"]
      "native-routing" =>
        [
          "routing/native_profile_test.mbt", "routing/peer_test.mbt", "routing/lease_test.mbt",
        ]
      "firmware" | "lab-reference" =>
        [
          "firmware/board_test.mbt", "firmware/image_test.mbt", "firmware/rescue_test.mbt",
          "firmware/session_test.mbt",
        ]
      _ => []
    }
    if !targets.is_empty() {
      let filters = match (file, options) {
        ("lab-reference", []) =>
          [
            "lab reference remains isolated", "isolated IPv4 routing", "factory reset",
          ].map(part => ["--filter", "*" + part + "*"])
        ("lab-reference", _) =>
          fail("Use firmware --filter to select other cases")
        ("storage", []) => [["--filter", "settings storage faults*"]]
        ("storage", _) => fail("Use routing --filter to select other cases")
        ("routing" | "firmware", [arg]) if arg.strip_prefix(
            "--test-name-pattern=",
          )
          is Some(pattern) &&
          pattern.contains("|") =>
          pattern
          .split("|")
          .map(part => ["--filter", "*" + part.to_owned() + "*"])
          .to_array()
        _ => [test_flags(options)]
      }
      for filter in filters {
        moon.push(host_test(targets, filter))
      }
    } else if file is ("dashboard" | "rescue-subscription") {
      if file == "dashboard" {
        moon.push([
          "-C", "tests/e2e/browser", "build", "dashboard/probe", "--deny-warn",
        ])
      } else {
        moon.push([
          "-C", "tests/e2e/ffi-client", "build", "--target", "wasm-gc", "--release",
          "--deny-warn",
        ])
        moon.push(["-C", "tests/e2e/rescue-fixture", "build", "--deny-warn"])
        moon.push([
          "-C", "tests/e2e/browser", "build", "rescue-subscription/probe", "--deny-warn",
        ])
      }
      moon.push(
        [
          "run",
          "tools/browser.mbtx",
          "--target",
          "native",
          "--deny-warn",
          "--",
          file,
          ..test_flags(options),
        ],
      )
    } else {
      fail("Unknown E2E suite: " + file)
    }
  }
  { moon, }
}

///|
/// Expand shards and standalone commands before resolving suite groups.
fn select(suite : String, options : ArrayView[String]) -> Plan raise {
  match (suite, options) {
    ("installed", ["--test-shard=1/2"]) => return plan(cases("firmware"), [])
    ("installed", ["--test-shard=2/2"]) => return plan(cases("fallback"), [])
    _ => ()
  }
  match suite {
    "bpi-r3-native-shell"
    | "bpi-r3-watchdog"
    | "bpi-r3-operations"
    | "bpi-r3-identity"
    | "bpi-r3-native-wan"
    | "bpi-r3-native-idle"
    | "bpi-r3-tf-maintenance"
    | "bpi-r3-production-uart"
    | "bpi-r3-compact"
    | "bpi-r3-rescue" => {
      let name = suite["bpi-r3-".length():]
        .to_owned()
        .replace_all(old="-", new="_")
      let files = if name == "native_shell" {
        [
          "bpi_r3/native_shell_test.mbt", "bpi_r3/card_test.mbt", "bpi_r3/serial_test.mbt",
        ]
      } else {
        ["bpi_r3/" + name + "_test.mbt"]
      }
      return { moon: [host_test(files, test_flags(options))], }
    }
    "host-tools"
    | "tools"
    | "image-tools"
    | "image-busybox-audit"
    | "forwarding-trace"
    | "forwarding-summary"
    | "https-trace"
    | "tcp-summary"
    | "trace-steps" => {
      let files = if suite == "host-tools" {
        ["--package", "openlepus/host-tools"]
      } else {
        [suite.replace_all(old="-", new="_") + "_test.mbt"]
      }
      return { moon: [host_test(files, test_flags(options))], }
    }
    "audit-image" => {
      guard options is [file] else { fail(usage) }
      let input = if file.has_prefix("/") {
        file
      } else {
        @env.current_dir().unwrap() + "/" + file
      }
      return {
        moon: [
          [
            "-C", "tests/e2e/host", "run", "audit", "--target", "native", "--target-dir",
            "_build/audit", "--deny-warn", "--", input,
          ],
        ],
      }
    }
    "archive-sizes" => {
      guard options is [profile] && profile is ("tf-local" | "hardware") else {
        fail(usage)
      }
      return {
        moon: [
          [
            "-C", "tests/e2e/host", "run", "sizes", "--target", "native", "--deny-warn",
            "--", profile,
          ],
        ],
      }
    }
    "bpi-r3-trace" | "bpi-r3-wired" => {
      guard options.length() == (if suite == "bpi-r3-trace" { 1 } else { 5 }) else {
        fail(usage)
      }
      let args = [options[0]]
      for path in options[1:] {
        args.push(
          if path.has_prefix("/") {
            path
          } else {
            @env.current_dir().unwrap() + "/" + path
          },
        )
      }
      return {
        moon: [
          [
            "-C", "tests/e2e/host", "run", "bpi_r3/trace", "--target", "native",
            "--deny-warn", "--", ..args,
          ],
        ],
      }
    }
    "switch-web" => {
      guard options is [_, ..] else { fail(usage) }
      return {
        moon: [
          [
            "-C", "../e2e/host", "test", "zephyr", "--target", "native", "--deny-warn",
          ],
        ],
      }
    }
    "freebsd-router" => {
      guard options is [root] && root.has_prefix("/") else { fail(usage) }
      return {
        moon: [
          [
            "-C",
            root + "/tests/e2e/host",
            "test",
            "freebsd",
            "--target",
            "native",
            "--deny-warn",
          ],
        ],
      }
    }
    "prepare-layouts"
    | "providers"
    | "layout-archives"
    | "layout-lifecycle"
    | "bench"
    | "bench-client"
    | "bench-dns"
    | "bench-offer"
    | "bench-run"
    | "bench-clients"
    | "bench-summary" =>
      return {
        moon: [
          ["run", "tools/service-experiments.mbtx", "--", suite, ..options],
        ],
      }
    _ => return plan(cases(suite), options)
  }
}

///|
async fn main {
  let (preview, args) = match @env.args()[1:] {
    ["--help"] => return println(usage)
    ["--preview", .. rest] => (true, rest)
    args => (false, args)
  }
  let (timeout, args) = match args {
    ["--timeout-ms", value, .. rest] => {
      let ms = @string.parse_int(value, radix=10)
      guard ms > 0 else { fail(usage) }
      (Some(ms), rest)
    }
    args => (None, args)
  }
  guard args is [suite, .. options] else { fail(usage) }

  let extra_env : Map[String, String] = Map([])
  if suite == "switch-web" {
    guard options is [elf, .. rest] else { fail(usage) }
    let mode = match rest {
      [] => ""
      [m] if m
        is ("--serve" | "--network-only" | "--vlans-only" | "--dhcp-only") => m
      _ => fail(usage)
    }
    extra_env["OPENLEPUS_SWITCH_ELF"] = if elf.has_prefix("/") {
      elf
    } else {
      @env.current_dir().unwrap() + "/" + elf
    }
    extra_env["OPENLEPUS_SWITCH_MODE"] = mode
  }
  if suite == "freebsd-router" {
    extra_env["OPENLEPUS_FREEBSD_LAB"] = @env.current_dir().unwrap()
  }
  let { moon, } = select(suite, options)
  if preview {
    return println(
      (
        {
          "moon": Json::array(
            moon.map(args => Json::array(args.map(Json::string))),
          ),
        } : Json).stringify(),
    )
  }
  let plan = @sh.task(suite, () => {
    async fn run_moon(args : Array[String]) -> Unit {
      let start = @async.now()
      defer (if @env.get_env_var("GITHUB_ACTIONS") == Some("true") &&
        args[:] is ["-C", "tests/e2e/host", "test", ..] {
        println("e2e-ms \{@async.now() - start} suite/\{suite}")
      })
      // The compiler, native supervisor and test driver have different PIDs.
      // Cancel their private Linux process group on an outer deadline.
      @async.with_task_group(group => {
        let child = @process.spawn(
          group,
          "setsid",
          ["moon", ..args],
          extra_env~,
        )
        let status = {
          errdefer @async.protect_from_cancel(() => {
            ignore(@process.run("kill", ["-TERM", "--", "-\{child.pid}"]))
          })
          child.wait()
        }
        if suite == "audit-image" && status is (1 | 2) {
          @env.exit(status)
        }
        guard status == 0 else { fail("MoonBit test command failed") }
      })
    }
    if suite == "guest-quick" {
      @async.with_task_group(group => {
        group.spawn_bg(() => run_moon(moon[0]))
        for args in moon[1:] {
          run_moon(args)
        }
      })
    } else {
      for args in moon {
        run_moon(args)
      }
    }
  })
  async fn execute() -> Unit {
    plan.run() catch {
      @sh.ActionFailed(_, cause) => raise cause
      e => raise e
    }
  }
  match timeout {
    Some(ms) => @async.with_timeout(ms, execute)
    None => execute()
  }
}
