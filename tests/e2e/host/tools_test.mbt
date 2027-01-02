///|
let echo_args = "printf '%s\\n' \"$@\""

///|
fn relative_dir(d : String) -> String raise {
  @path.Path(d).relative(base=@path.Path(root)).to_string()
}

///|
fn lines(out : String) -> Array[String] {
  out.trim_end().split("\n").map(line => line.to_owned()).to_array()
}

///|
async fn drivers(dir : String, name : String) -> Unit {
  ignore(
    run(
      "moon",
      [
        "run",
        "tools/arm64/driver.mbtx",
        "--target",
        "native",
        "--",
        "install",
        dir + "/" + name,
      ],
      timeout=60000,
    ).ok(),
  )
}

///|
async test "the launcher and tests use only the selected build directory" {
  for unset in [true, false] {
    let args : Array[String] = if unset {
      ["-u", "OPENLEPUS_BUILD_DIR"]
    } else {
      ["OPENLEPUS_BUILD_DIR="]
    }
    let result = run(
      "env",
      [..args, "moon", "run", "tools/build.mbtx", "--", "root"],
    )
    assert_eq(result.ok().trim().to_owned(), root + "/_build")
  }
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  executable(d + "/qemu-system-aarch64", echo_args)
  let env = path_env(d)
  env["OPENLEPUS_BUILD_DIR"] = relative_dir(d)
  async fn launch() -> Run {
    tool("run", ["guest"], env~)
  }
  let kernel = "kernel/out/arch/arm64/boot/Image"
  let archive = "kernel/root.sqfs"
  for directory in [false, true] {
    if directory {
      @fs.mkdir(d + "/kernel/out/arch/arm64/boot", recursive=true)
      @fs.write_text(d + "/" + kernel, "")
      @fs.mkdir(d + "/" + archive)
    }
    let missing = launch()
    assert_eq(missing.code, 1)
    assert_true(missing.err.contains("Build the kernel"))
  }
  @fs.remove(d + "/" + archive, recursive=true)
  @fs.write_text(d + "/" + archive, "")
  for path in [relative_dir(d), d] {
    env["OPENLEPUS_BUILD_DIR"] = path
    let flags = lines(launch().ok())
    for (flag, file) in [("-kernel", kernel), ("-drive", archive)] {
      assert_eq(@shared.build_path(root, path, file), d + "/" + file)
      guard flags.search(flag) is Some(i) else { fail("missing " + flag) }
      let arg = @path.Path(
        if flag == "-drive" {
          flags[i + 1]
          .strip_prefix("if=none,format=raw,readonly=on,id=sysroot,file=")
          .unwrap()
          .to_owned()
        } else {
          flags[i + 1]
        },
      )
      let actual = if arg.is_absolute() {
        arg
      } else {
        @path.Path(root).join(arg)
      }
      assert_eq(actual.normalize().to_string(), d + "/" + file)
    }
  }
}

///|
async test "system trials use the same emulator for version checks and guest launches" {
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  for
    input in [
      "kernel/out/arch/arm64/boot/Image", "kernel/root.sqfs", "lab.sqfs", "admin/root.sqfs",
      "wired/router.cpio", "wired/identity.cpio", "wired/root.sqfs",
    ] {
    let path = d + "/" + input
    @fs.mkdir(
      @path.Path(path).dirname().to_string(),
      recursive=true,
      allow_existing=true,
    )
    @fs.write_text(path, input)
  }
  @fs.mkdir(d + "/qemu/bin", recursive=true)
  executable(d + "/qemu/bin/qemu-system-aarch64", "echo emulator-pinned")
  let moon = run("which", ["moon"]).ok().trim().to_owned()
  executable(d + "/moon", "exec qemu-system-aarch64 --version")
  let env = path_env(d)
  env["OPENLEPUS_BUILD_DIR"] = d
  env["GITHUB_STEP_SUMMARY"] = ""
  async fn versions(option : String) -> Array[String] {
    lines(run(moon, ["run", "tools/run.mbtx", "--", "test", option], env~).ok()).filter(line => {
        line.has_prefix("emulator-")
      },
    )
  }
  assert_eq(versions("--quick"), Array::make(3, "emulator-pinned"))
  executable(d + "/qemu-system-aarch64", "echo emulator-baseline")
  assert_eq(
    versions("--compare"),
    [..Array::make(4, "emulator-baseline"), ..Array::make(4, "emulator-pinned")],
  )
  executable(d + "/qemu-system-aarch64", "echo emulator-pinned")
  let same = run(
    moon,
    ["run", "tools/run.mbtx", "--", "test", "--compare"],
    env~,
  )
  assert_true(
    same.code != 0 && same.err.contains("Select a different baseline"),
  )
}

///|
async test "build plans preserve paths and reject invalid options" {
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  let env = { "OPENLEPUS_BUILD_DIR": relative_dir(d) }
  let checked = Set([])
  for
    row in [
      ["build", "arm64", "guest"],
      ["run", "probe", "rescue"],
      ["run", "test", "--compare"],
      ["build", "qemu"],
      ["build", "qemu", "bpi-r3"],
      ["build", "kernel", "bpi-r3"],
      ["build", "arm64", "device"],
      ["build", "arm64", "probe"],
      ["image", "device"],
      ["image", "bpi-r3"],
      ["image", "device", "--watchdog"],
      ["image", "bpi-r3", "--watchdog"],
      ["image", "factory", "--direct"],
      ["image", "factory", "--direct", "--lab-reference"],
      ["image", "factory", "--efi", "--lab-reference"],
      ["image", "update", "test-2", "--direct", "--lab-reference", "--pad-test"],
      ["firmware", "loader"],
      ["firmware", "rescue"],
      ["firmware", "rescue", "--direct"],
      ["build", "board-check"],
      ["run", "coverage", "--ci"],
    ] {
    guard row is [name, .. target] else { fail("empty command") }
    async fn plan(args : Array[String]) -> Run {
      tool(name, [..args, ..target], env~)
    }
    let preview = plan(["--preview"]).ok()
    assert_false(preview.contains("openlepus build"))
    if name == "firmware" {
      ordered(preview, ["lld-link ", "/timestamp:0 "])
    }
    if !checked.insert_and_check(name) {
      continue
    }
    assert_true(
      tool(name, ["--help"], env~).ok().contains("tools/" + name + ".mbtx"),
    )
    let bad = plan(["--preview", "--jobs", "0"])
    assert_true(bad.code != 0)
    ordered(bad.err, ["--jobs", "positive integer"])
    for
      (args, prefix) in [
        (["--mermaid"], "flowchart LR"),
        (["--dot", "--jobs", "1"], "digraph "),
      ] {
      let graph = plan(args).ok()
      assert_true(graph.has_prefix(prefix))
      assert_false(graph.contains("openlepus build"))
    }
  }
  for
    args in [
      ["factory", "--direct", "--lab-reference", "--lab-reference"],
      ["factory", "--direct", "--native-shell", "--lab-reference"],
      [
        "update", "test-2", "--direct", "--maintenance-installation", "--lab-reference",
      ],
      ["device", "--watchdog", "--hardware"],
      ["bpi-r3", "--watchdog", "--hardware", "macs"],
    ] {
    assert_true(tool("image", ["--preview", ..args], env~).code != 0)
  }
  assert_true(tool("firmware", ["http", d + "/absent.fd"], env~).code != 0)
  assert_eq(@fs.readdir(d), [])
}

///|
fn card_field(html : String, id : String) -> String raise {
  guard html.split_once("id=\"" + id + "\"") is Some((_, tag)) &&
    tag.split_once(">") is Some((_, body)) &&
    body.split_once("<") is Some((field, _)) &&
    !field.is_empty() else {
    fail("missing setup field " + id)
  }
  field.to_owned()
}

///|
async test "each build makes a private offline setup card without logging its contents" {
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  let cards = []
  for name in ["first", "second"] {
    let dir = d + "/" + name
    let result = tool("image", ["identity", dir, "Direct EFI"])
    assert_eq(result.code, 0)
    let html = @fs.read_text(dir + "/setup.html")
    assert_eq(mode(dir + "/setup.html"), "600")
    contains_all(html, ["lang=\"zh-CN\"", "lang=\"en\""])
    for
      part in ["<script", "<form", "src=", "id=\"username\"", "id=\"password\""] {
      assert_false(html.to_lower().contains(part))
    }
    assert_true(
      card_field(html, "lan") == "https://10.42.0.1:443/" &&
      card_field(html, "loopback") == "https://127.0.0.1:9443/",
    )
    let fields = ["fingerprint", "device"].map(id => card_field(html, id))
    for field in fields {
      assert_false((result.out + result.err).contains(field))
    }
    cards.push(fields)
  }
  for i in 0..<2 {
    assert_true(cards[0][i] != cards[1][i])
  }
}

///|
async test "Web Rescue test flags reject invalid or incompatible profiles before building" {
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  for
    (probe, metrics, args, dhcp, dns) in [
      ("yes", "0", [], "0", "0"),
      ("0", "2", ["--direct"], "0", "0"),
      ("1", "0", ["--media-test"], "0", "0"),
      ("0", "1", ["--media-test"], "0", "0"),
      ("0", "0", [], "yes", "0"),
      ("1", "0", [], "1", "0"),
      ("0", "0", ["--media-test"], "1", "0"),
      ("0", "0", [], "0", "1"),
      ("0", "1", ["--recovery"], "1", "yes"),
      ("1", "0", [], "1", "1"),
      ("0", "0", ["--media-test"], "1", "1"),
    ] {
    let result = tool("firmware", ["rescue", ..args], env={
      "OPENLEPUS_BUILD_DIR": d,
      "OPENLEPUS_RESCUE_PROBE": probe,
      "OPENLEPUS_RESCUE_METRICS": metrics,
      "OPENLEPUS_RESCUE_DHCP": dhcp,
      "OPENLEPUS_RESCUE_DNS": dns,
    })
    assert_eq(result.code, 2, msg=result.err)
    assert_eq(@fs.readdir(d), [])
  }
}

///|
async test "only the ARM64 production service overrides release optimization" {
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  drivers(d, "aarch64-linux-musl-clang")
  let env = path_env(d)
  env["OPENLEPUS_SYSROOT"] = d
  env["OPENLEPUS_ORDERED"] = "0"
  async fn compile(args : Array[String]) -> Run {
    run(d + "/aarch64-linux-musl-clang", args, env~, timeout=3000)
  }
  executable(d + "/clang", echo_args)
  for name in ["providers_production", "providers", "device", "runtime"] {
    let stem = d + "/with spaces/" + name
    let args = ["-c", "-O2", "-o", stem + ".o", stem + ".c"]
    let flags = lines(compile(args).ok())
    assert_eq(flags.contains("-Os"), name == "providers_production")
    assert_eq(
      flags.last(),
      Some(if name == "providers_production" { "-Os" } else { stem + ".c" }),
    )
  }
  let response = d + "/large invocation.rsp"
  @fs.write_text(response, "-c\n")
  assert_true(lines(compile(["@" + response]).ok()).contains("@" + response))
  assert_eq(@fs.read_text(response), "-c\n")
  // Model a child still holding the previous executable open for writing.
  let previous = @fs.open(d + "/clang", mode=WriteOnly)
  defer previous.close()
  for (cmd, code) in [("exit 42", 42), ("kill -TERM $$", 143)] {
    executable(d + "/clang", cmd)
    let result = compile(["-c", "runtime.c"])
    assert_eq(result.code, code, msg=result.err)
  }
}

///|
async test "ARM64 links use the target builtins after musl and leave compile-only calls alone" {
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  executable(d + "/clang", echo_args)
  drivers(d, "aarch64-linux-musl-clang")
  let env = path_env(d)
  env["OPENLEPUS_SYSROOT"] = d
  async fn driver(args : Array[String]) -> Array[String] {
    let flags = lines(
      run(d + "/aarch64-linux-musl-clang", args, env~, timeout=3000).ok(),
    )
    assert_true(flags.contains("--target=aarch64-linux-musl"))
    assert_true(flags.contains("--sysroot=" + d))
    flags
  }
  let compile = driver(["-c", "runtime source.c"])
  assert_true(compile is [.., "-c", "runtime source.c"])
  assert_false(compile.any(arg => arg.has_suffix(".a") || arg.has_suffix(".o")))
  let link = driver(["runtime object.o"])
  for flag in ["-static", "-nostdlib", "-fuse-ld=lld"] {
    assert_true(link.contains(flag))
  }
  assert_eq(link[link.length() - 4:].to_owned(), [
    "runtime object.o",
    "-lc",
    d + "/libclang_rt.builtins-aarch64.a",
    d + "/usr/lib/aarch64-linux-musl/crtn.o",
  ])
}

///|
async test "the guest launcher rejects invalid arguments before starting QEMU" {
  for
    args in [
      ["1023"],
      ["65536"],
      ["0x401"],
      ["8787", "127"],
      ["8787", "4097"],
      ["8787", ""],
      ["8787", "512", "extra"],
    ] {
    let result = tool("run", ["guest", ..args])
    assert_eq(result.code, 2)
    assert_true(result.err.contains("Usage: moon run tools/run.mbtx -- guest"))
  }
}

///|
async test "fetch CLI handles escaped paths and reports checksum failures" {
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  let source = d + "/local source"
  let cached = d + "/cached file"
  let contents = "fixture\n"
  let digest = @hex.encode(@sha256.sum256(@utf8.encode(contents)))
  let url = "file://" +
    source.replace_all(old=" ", new="%20").replace_all(old="|", new="%7C")
  @fs.write_text(source, contents)
  assert_eq(tool("build", ["fetch", cached, digest, url]).code, 0)
  assert_eq(@fs.read_text(cached), contents)
  let rejected = tool("build", ["fetch", cached, "0".repeat(64), url])
  assert_eq(rejected.code, 1)
  assert_true(rejected.err.contains("Checksum failed"))
  assert_eq(@fs.read_text(cached), contents)
}

///|
async test "E2E plans preserve MoonBit filters, shard boundaries and file order" {
  async fn preview(args : Array[String]) -> Json {
    @json.parse(tool("e2e", ["--preview", ..args]).ok())
  }
  assert_eq(preview(["installed", "--test-shard=1/2"]), {
    "moon": [
      [
        "-C", "tests/e2e/host", "test", "firmware/board_test.mbt", "firmware/image_test.mbt",
        "firmware/rescue_test.mbt", "firmware/session_test.mbt", "--target", "native",
        "--deny-warn",
      ],
    ],
  })
  assert_eq(preview(["installed", "--test-shard=2/2"]), {
    "moon": [
      [
        "-C", "tests/e2e/host", "test", "firmware/fallback_test.mbt", "--target",
        "native", "--deny-warn",
      ],
    ],
  })
  assert_eq(preview(["native-routing"]), {
    "moon": [
      [
        "-C", "tests/e2e/host", "test", "routing/native_profile_test.mbt", "routing/peer_test.mbt",
        "routing/lease_test.mbt", "--target", "native", "--deny-warn",
      ],
    ],
  })
  assert_true(tool("e2e", ["--preview", "../outside"]).code != 0)
}

///|
/// Replace the nested Moon test command in PATH. Record its actual PID before
/// exec so the check observes cancellation independently of the launcher.
async test "E2E failure keeps diagnostics and a deadline cancels the test child" {
  ignore(
    run("moon", [
      "-C", "tests/e2e/tool-tests", "build", "e2e", "--target", "native", "--deny-warn",
    ]).ok(),
  )
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  let env = path_env(d)
  async fn nested(flags : Array[String]) -> Run {
    run(
      root + "/tests/e2e/tool-tests/_build/native/debug/build/e2e/e2e.exe",
      [..flags, "tools"],
      cwd=d,
      env~,
    )
  }
  executable(d + "/moon", "echo 'deliberate fixture failure' >&2\nexit 1")
  let failure = nested([])
  assert_eq(failure.code, 1)
  assert_true(
    (failure.out + failure.err).contains("deliberate fixture failure"),
  )
  executable(d + "/moon", "echo $$ >child\nexec sleep 10")
  let timeout = nested(["--timeout-ms", "1500"])
  assert_eq(timeout.code, 1)
  assert_true(timeout.err.contains("TimeoutError"))
  let pid = @fs.read_text(d + "/child").trim().to_owned()
  assert_true(!pid.is_empty() && pid.iter().all(c => c is ('0'..<='9')))
  assert_false(@fs.exists("/proc/" + pid))
}
