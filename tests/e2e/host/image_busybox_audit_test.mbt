///|
async fn commands(
  d : String,
  name~ : String = "bin/ps",
  ino~ : Int32 = 1,
  count~ : Int32 = 2,
  payload~ : String = "commands",
  extra~ : Array[Bytes] = [],
  boot~ : Int32 = 2,
  first~ : String = "",
  mode~ : Int32 = 0o100755,
) -> Json {
  let image = newc(
    [
      entry("sbin/lepus", 0o100755, first, 1, links=count),
      entry(name, mode, payload, ino, links=count),
      entry("init", 0o100755, "init", boot, links=2),
      entry("sbin/init", 0o100755, "", boot, links=2),
      entry("sbin/nft", 0o100755, "nft", 3),
      ..extra,
    ],
  )
  inspect_image(d, image, op="commands", args=[
    ["/sbin/lepus", "/bin/ps"],
    "commands",
    "init",
  ])
}

///|
async fn system_files(
  d : String,
  expected : Array[Json],
  program~ : String = "nft",
  mode~ : Int32 = 0o100755,
  links~ : Int32 = 1,
  link~ : String = "ld-musl-aarch64.so.1\u0000",
  notice~ : String? = Some("notice"),
  extra~ : Array[Bytes] = [],
) -> Json {
  let files = [
    entry("sbin/nft", mode, program, 1, links~),
    entry("lib/libc.musl-aarch64.so.1", 0o120777, link, 2),
  ]
  if notice is Some(body) {
    files.push(
      entry("usr/share/licenses/moonnetlink/LICENSE", 0o100644, body, 3),
    )
  }
  inspect_image(d, newc([..files, ..extra]), op="system", args=expected)
}

///|
async fn label_check(
  d : String,
  label : String,
  body~ : String = "abc",
  mode~ : Int32 = 0o100444,
) -> Json {
  inspect_image(
    d,
    newc([
      entry("sbin/lepus", 0o100755, "", 1, links=2),
      entry("sbin/network", 0o100755, body, 1, links=2),
      entry("etc/release", mode, label, 2),
    ]),
    op="label",
  )
}

///|
fn concat(parts : Array[Bytes]) -> Bytes {
  let buf = @buffer.Buffer()
  for part in parts {
    buf.write_bytesview(part)
  }
  buf.to_bytes()
}

///|
/// Unlike GNU cpio, gen_init_cpio includes a trailing NUL in link data.
fn entry(
  name : String,
  mode : Int32,
  data : String,
  ino : Int32,
  links~ : Int32 = 1,
) -> Bytes {
  let filename = @utf8.encode(name + "\u0000")
  let body = @utf8.encode(data)
  let buf = @buffer.Buffer()
  buf.write_bytesview(b"070701")
  for
    value in [
      ino,
      mode,
      0,
      0,
      links,
      0,
      body.length(),
      0,
      0,
      0,
      0,
      filename.length(),
      0,
    ] {
    buf.write_string_utf8(value.to_string(radix=16).pad_start(8, '0'))
  }
  for part in [filename, body] {
    buf.write_bytesview(part)
    buf.write_bytesview(Bytes::make((4 - buf.length() % 4) % 4, 0))
  }
  buf.to_bytes()
}

///|
fn newc(entries : Array[Bytes]) -> Bytes {
  concat([..entries, entry("TRAILER!!!", 0, "", 0)])
}

///|
async fn fixture() -> String {
  let dir = workspace()
  errdefer @fs.remove(dir, recursive=true)
  @fs.mkdir(dir + "/bin")
  @fs.mkdir(dir + "/sbin")
  dir
}

///|
async fn archive(dir : String, names : Array[String]) -> Bytes {
  let list = dir + "/names"
  @fs.write_text(list, names.join("\n") + "\n")
  @process.run(
    "cpio",
    ["--create", "--format=newc", "--quiet"],
    cwd=dir,
    stdin=FromFile(list),
    stdout=Collect,
    accepted_exit_code=c => c == 0,
  ).stdout_binary()
}

///|
async fn inspect_image(
  dir : String,
  image : Bytes,
  op~ : String = "audit",
  args~ : Array[Json] = [],
) -> Json {
  let path = dir + "/image.cpio"
  @fs.write_binary(path, image)
  let a = @shared.open_archive(image)
  try {
    match (op, args) {
      ("audit", _) => @shared.audit(a)
      ("parse", _) =>
        match @json.parse(@shared.archive_index(a)) {
          String(reason) => fail(reason)
          v => v
        }
      ("inodes", _) =>
        Json::array(args.map(v => s(@shared.inode(a, @json.from_json(v)))))
      ("commands", [paths, String(binary), String(init)]) => {
        @shared.check_commands(
          a,
          @json.from_json(paths),
          @utf8.encode(binary),
          @utf8.encode(init),
          false,
        )
        Json::null()
      }
      ("system", _) => {
        let files = @shared.new_system()
        for spec in args {
          let (name, mode, data) : (String, Int32, String) = @json.from_json(
            spec,
          )
          @shared.expect_file(files, name, mode, @utf8.encode(data))
        }
        @shared.check_system(a, files, [])
        Json::empty_object()
      }
      ("sizes", _) => @shared.sizes(a)
      ("label", _) => s(@shared.tf_label(a))
      _ => fail("unexpected archive operation")
    }
  } catch {
    err => ({ "error": s(err.to_string()) } : Json)
  }
}

///|
fn rejects(result : Json, reason : String) -> Unit raise {
  guard result is { "error": String(msg), .. } else {
    fail("expected rejection " + reason)
  }
  assert_true(msg.contains(reason), msg~)
}

///|
fn finding(result : Json, reason : String, name~ : String = "") -> Unit raise {
  guard result is Array(rows) else { fail("missing findings") }
  assert_true(
    rows.any(row => {
      row is { "name": String(path), "reason": String(why), .. } &&
      why == reason &&
      (name == "" || path == name)
    }),
    msg=reason,
  )
}

///|
async test "a clean image permits unrelated ELF strings and native shell links" {
  let d = fixture()
  defer @fs.remove(d, recursive=true)
  @fs.write_binary(
    d + "/bin/lepus",
    b"\x7fELFan unavailable /bin/busybox path",
    permission=0o755,
  )
  ignore(run("ln", ["bin/lepus", "bin/lsh"], cwd=d).ok())
  @fs.write_text(d + "/sbin/helper", "#!/bin/lsh\nstatus\n", permission=0o755)
  assert_eq(
    inspect_image(
      d,
      archive(d, ["bin", "sbin", "bin/lepus", "bin/lsh", "sbin/helper"]),
    ),
    [],
  )
  assert_eq(@json.parse(tool("e2e", ["audit-image", d + "/image.cpio"]).ok()), [])
}

///|
async test "detect BusyBox, hard and symbolic links and dependent scripts" {
  let d = fixture()
  defer @fs.remove(d, recursive=true)
  @fs.write_binary(
    d + "/bin/busybox",
    b"\x7fELFBusyBox v1.37.0",
    permission=0o755,
  )
  ignore(run("ln", ["bin/busybox", "bin/uptime"], cwd=d).ok())
  @fs.symlink(target="busybox", d + "/bin/sh")
  @fs.symlink(target="sh", d + "/bin/login")
  @fs.write_text(d + "/sbin/helper", "#!/bin/login\nstatus\n", permission=0o755)
  @fs.write_text(
    d + "/sbin/other",
    "#!/bin/other\nexec /bin/busybox ip link\n",
    permission=0o755,
  )
  let image = archive(d, [
    "bin", "sbin", "bin/busybox", "bin/uptime", "bin/sh", "bin/login", "sbin/helper",
    "sbin/other",
  ])
  guard inspect_image(d, image, op="inodes", args=[
      "/bin/busybox", "/bin/uptime",
    ])
    is [String(a), String(b)] else {
    fail("missing inode")
  }
  assert_eq(a, b)
  let out = inspect_image(d, image)
  finding(out, "busybox-named entry", name="/bin/busybox")
  finding(out, "busybox ELF signature")
  finding(out, "hard link to busybox", name="/bin/uptime")
  for path in ["/bin/sh", "/bin/login"] {
    finding(out, "link to busybox", name=path)
  }
  for path in ["/sbin/helper", "/sbin/other"] {
    finding(out, "script depends on busybox", name=path)
  }
  finding(out, "script interpreter absent", name="/sbin/other")
  let cmd = tool("e2e", ["audit-image", d + "/image.cpio"])
  assert_eq(cmd.code, 1)
  assert_eq(@json.parse(cmd.out), out)
}

///|
async fn absent_shell(interpreter : String) -> Unit {
  let d = fixture()
  defer @fs.remove(d, recursive=true)
  @fs.write_text(
    d + "/sbin/helper",
    "#!" + interpreter + "\nstatus\n",
    permission=0o755,
  )
  let out = inspect_image(d, archive(d, ["sbin", "sbin/helper"]))
  finding(out, "script interpreter absent")
  finding(out, "script requires a shell")
}

///|
async test "report a missing conventional shell even without a BusyBox file" {
  absent_shell("/bin/sh")
}

///|
async test "detect shells selected by env options" {
  absent_shell("/usr/bin/env -S sh -e")
}

///|
async test "identify a renamed standalone BusyBox without inventing a hard link" {
  let d = fixture()
  defer @fs.remove(d, recursive=true)
  @fs.write_binary(
    d + "/bin/utility",
    b"\x7fELFBusyBox v1.37.0",
    permission=0o755,
  )
  assert_eq(inspect_image(d, archive(d, ["bin", "bin/utility"])), [
    { "name": "/bin/utility", "reason": "busybox ELF signature" },
  ])
}

///|
async test "detect gen_init_cpio NUL-terminated symlink targets" {
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  fn link(data : String) -> Bytes {
    newc([entry("bin/login", 0o120777, data, 1)])
  }
  finding(
    inspect_image(d, link("busybox\u0000")),
    "link to busybox",
    name="/bin/login",
  )
  rejects(
    inspect_image(d, link("busy\u0000box\u0000")),
    "invalid symlink target",
  )
}

///|
async test "reject malformed, truncated and appended archives" {
  let d = fixture()
  defer @fs.remove(d, recursive=true)
  @fs.write_text(d + "/bin/lepus", "native", permission=0o755)
  let image = archive(d, ["bin", "bin/lepus"])
  for
    bytes in [b"not an archive", image[:112].to_owned(), concat([image, image])] {
    rejects(inspect_image(d, bytes, op="parse"), "")
  }
  assert_eq(tool("e2e", ["audit-image", d + "/image.cpio"]).code, 2)
}

///|
async test "reject symlink cycles instead of reporting a clean image" {
  let d = fixture()
  defer @fs.remove(d, recursive=true)
  @fs.symlink(target="two", d + "/bin/one")
  @fs.symlink(target="one", d + "/bin/two")
  rejects(
    inspect_image(d, archive(d, ["bin", "bin/one", "bin/two"])),
    "invalid symlink chain",
  )
}

///|
async test "command archives require exact paths, independent PID 1 and a single payload per group" {
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  assert_eq(commands(d), Json::null())
  rejects(commands(d, name="sbin/ps"), "command paths")
  rejects(commands(d, ino=5), "sbin/lepus")
  rejects(commands(d, boot=1), "sbin/lepus")
  rejects(commands(d, count=3), "sbin/lepus")
  rejects(commands(d, mode=0o120777), "bin/ps")
  rejects(commands(d, payload="init"), "wrong executable")
  rejects(commands(d, first="commands"), "sbin/lepus")
  rejects(
    commands(d, extra=[entry("usr/bin/lab", 0o100755, "commands", 5)]),
    "command paths",
  )
  rejects(
    commands(d, extra=[entry("other", 0o100755, "", 1, links=2)]),
    "sbin/lepus",
  )
}

///|
async test "device dependencies retain their payload, mode, links and license" {
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  let loader = "ld-musl-aarch64.so.1\u0000"
  let license = "usr/share/licenses/moonnetlink/LICENSE"
  let expected : Array[Json] = [
    ["/sbin/nft", num(0o100755), "nft"],
    ["/lib/libc.musl-aarch64.so.1", num(0o120777), s(loader)],
    [s("/" + license), num(0o100644), "notice"],
  ]
  assert_eq(system_files(d, expected), Json::empty_object())
  rejects(system_files(d, expected, program="fixture"), "wrong payload")
  rejects(system_files(d, expected, mode=0o120777), "sbin/nft")
  rejects(system_files(d, expected, links=2), "sbin/nft")
  rejects(system_files(d, expected, link="other"), "wrong payload")
  let missing = system_files(d, expected, notice=None)
  rejects(missing, "missing")
  rejects(missing, "LICENSE")
  rejects(system_files(d, expected, notice=Some("")), "wrong payload")
  rejects(
    system_files(d, expected, extra=[entry("other", 0o100644, "", 1)]),
    "shared system inode",
  )
  for
    extra in [
      entry("usr/lib/libssl.so.3", 0o100644, "", 4),
      entry("opt/tool", 0o100755, "fixture", 4),
      entry("etc/hidden", 0o100644, "\u007fELF", 4),
    ] {
    rejects(system_files(d, expected, extra=[extra]), "unexpected system file")
  }
}

///|
async test "size accounting counts linked bytes once and rejects a repeated payload" {
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  async fn sizes(first : String) -> Json {
    inspect_image(
      d,
      newc([
        entry("init", 0o100755, first, 1, links=2),
        entry("sbin/init", 0o100755, "init", 1, links=2),
      ]),
      op="sizes",
    )
  }
  assert_eq(sizes(""), {
    "files": 2,
    "inodes": 1,
    "payload": 4,
    "web": 0,
    "nft": 0,
  })
  rejects(sizes("init"), "duplicate hard link payload")
}

///|
async test "TF label follows the stripped application across hard links" {
  let d = workspace()
  defer @fs.remove(d, recursive=true)
  let label = "dev-ba7816bf8f01cfea\n"
  assert_eq(label_check(d, label), s(label.trim().to_owned()))
  rejects(label_check(d, label, body="abcd"), "does not match")
  rejects(label_check(d, label, mode=0o100644), "writable")
  for
    bad in [
      "",
      label + "extra",
      label + "\n",
      "bad/" + label,
      "x".repeat(21) + label,
    ] {
    rejects(label_check(d, bad), "invalid TF build")
  }
}
