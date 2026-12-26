///|
fn commands(
  name~ : String = "bin/ps",
  ino~ : Int32 = 1,
  count~ : Int32 = 2,
  payload~ : String = "commands",
  extra~ : Array[Bytes] = [],
  boot~ : Int32 = 2,
  first~ : String = "",
  mode~ : Int32 = 0o100755,
) -> Unit raise {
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
  @shared.check_commands(
    @shared.open_archive(image),
    ["/sbin/lepus", "/bin/ps"],
    b"commands",
    b"init",
    false,
  )
}

///|
fn system_files(
  expected : @shared.SystemFiles,
  program~ : String = "nft",
  mode~ : Int32 = 0o100755,
  links~ : Int32 = 1,
  link~ : String = "ld-musl-aarch64.so.1\u0000",
  notice~ : String? = Some("notice"),
  extra~ : Array[Bytes] = [],
) -> Unit raise {
  let files = [
    entry("sbin/nft", mode, program, 1, links~),
    entry("lib/libc.musl-aarch64.so.1", 0o120777, link, 2),
  ]
  if notice is Some(body) {
    files.push(
      entry("usr/share/licenses/moonnetlink/LICENSE", 0o100644, body, 3),
    )
  }
  @shared.check_system(
    @shared.open_archive(newc([..files, ..extra])),
    expected,
    [],
  )
}

///|
fn label_check(
  label : String,
  body~ : String = "abc",
  mode~ : Int32 = 0o100444,
) -> String raise {
  @shared.tf_label(
    @shared.open_archive(
      newc([
        entry("sbin/lepus", 0o100755, "", 1, links=2),
        entry("sbin/network", 0o100755, body, 1, links=2),
        entry("etc/release", mode, label, 2),
      ]),
    ),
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
  uid~ : Int32 = 0,
  device~ : (Int32, Int32) = (0, 0),
) -> Bytes {
  let filename = @utf8.encode(name + "\u0000")
  let body = @utf8.encode(data)
  let buf = @buffer.Buffer()
  buf.write_bytesview(b"070701")
  for
    value in [
      ino,
      mode,
      uid,
      0,
      links,
      0,
      body.length(),
      0,
      0,
      device.0,
      device.1,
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
fn[T] rejects(check : () -> T raise, reason : String) -> Unit raise {
  let result = Ok(check()) catch { err => Err(err) }
  guard result is Err(err) else { fail("expected rejection " + reason) }
  let msg = err.to_string()
  assert_true(msg.contains(reason), msg~)
}

///|
fn tf_inventory(
  key~ : String = "/run/device/server.key\u0000",
  mode~ : Int32 = 0o040500,
  console~ : (Int32, Int32) = (5, 1),
  page~ : String = "en",
  uid~ : Int32 = 0,
  program~ : String = "program",
  extra~ : Array[Bytes] = [],
) -> Unit raise {
  let files = @shared.new_system()
  @shared.expect_file(
    files, "/etc/admin.key", 0o120777, b"/run/device/server.key\x00",
  )
  @shared.expect_file(files, "/etc/tf-local", 0o040500, b"")
  @shared.expect_file(files, "/dev/console", 0o020600, b"")
  @shared.expect_file(files, "/www/index.html", 0o100444, b"en")
  let items = [
    entry("etc/admin.key", 0o120777, key, 1),
    entry("etc/tf-local", mode, "", 2, links=2),
    entry("dev/console", 0o020600, "", 3, device=console),
    entry("www/index.html", 0o100444, page, 4),
    entry("sbin/lepus", 0o100755, program, 5, uid~),
    ..extra,
  ]
  @shared.check_template(
    @shared.open_archive(newc(items)),
    @shared.new_system(),
    ["/sbin/lepus"],
    files,
  )
}

///|
test "TF inventory rejects undeclared files, substituted resources and private material" {
  tf_inventory()
  let bad = "unexpected TF entry"
  rejects(() => tf_inventory(extra=[entry("etc/other", 0o100644, "", 6)]), bad)
  rejects(() => tf_inventory(key="/state/server.key\u0000"), bad)
  rejects(() => tf_inventory(mode=0o040755), bad)
  rejects(() => tf_inventory(console=(5, 2)), "wrong TF console")
  rejects(() => tf_inventory(page="zh"), bad)
  rejects(() => tf_inventory(uid=1000), "ownership")
  rejects(
    () => tf_inventory(program="-----BEGIN PRIVATE KEY-----"),
    "private material",
  )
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
    msg=name + " " + reason,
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
  let image = archive(d, ["bin", "sbin", "bin/lepus", "bin/lsh", "sbin/helper"])
  @fs.write_binary(d + "/image.cpio", image)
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
  let a = @shared.open_archive(image)
  assert_eq(@shared.inode(a, "/bin/busybox"), @shared.inode(a, "/bin/uptime"))
  let out = @shared.audit(a)
  @fs.write_binary(d + "/image.cpio", image)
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
async test "audit reports missing shell interpreters selected directly or through env" {
  let d = fixture()
  defer @fs.remove(d, recursive=true)
  for
    (name, interpreter) in [
      ("direct", "/bin/sh"),
      ("wrapped", "/usr/bin/env -S sh -e"),
    ] {
    @fs.write_text(
      d + "/sbin/" + name,
      "#!" + interpreter + "\nstatus\n",
      permission=0o755,
    )
  }
  let image = archive(d, ["sbin", "sbin/direct", "sbin/wrapped"])
  let out = @shared.audit(@shared.open_archive(image))
  for name in ["/sbin/direct", "/sbin/wrapped"] {
    finding(out, "script interpreter absent", name~)
    finding(out, "script requires a shell", name~)
  }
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
  assert_eq(
    @shared.audit(@shared.open_archive(archive(d, ["bin", "bin/utility"]))),
    [{ "name": "/bin/utility", "reason": "busybox ELF signature" }],
  )
}

///|
test "detect gen_init_cpio NUL-terminated symlink targets" {
  fn link(data : String) -> Bytes {
    newc([entry("bin/login", 0o120777, data, 1)])
  }
  finding(
    @shared.audit(@shared.open_archive(link("busybox\u0000"))),
    "link to busybox",
    name="/bin/login",
  )
  rejects(
    () => @shared.audit(@shared.open_archive(link("busy\u0000box\u0000"))),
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
    rejects(() => @shared.open_archive(bytes).paths(), "")
  }
  @fs.write_binary(d + "/image.cpio", concat([image, image]))
  assert_eq(tool("e2e", ["audit-image", d + "/image.cpio"]).code, 2)
}

///|
async test "reject symlink cycles instead of reporting a clean image" {
  let d = fixture()
  defer @fs.remove(d, recursive=true)
  @fs.symlink(target="two", d + "/bin/one")
  @fs.symlink(target="one", d + "/bin/two")
  let image = archive(d, ["bin", "bin/one", "bin/two"])
  rejects(
    () => @shared.audit(@shared.open_archive(image)),
    "invalid symlink chain",
  )
}

///|
test "command archives require exact paths, independent PID 1 and a single payload per group" {
  commands()
  rejects(() => commands(name="sbin/ps"), "command paths")
  rejects(() => commands(ino=5), "sbin/lepus")
  rejects(() => commands(boot=1), "sbin/lepus")
  rejects(() => commands(count=3), "sbin/lepus")
  rejects(() => commands(mode=0o120777), "bin/ps")
  rejects(() => commands(payload="init"), "wrong executable")
  rejects(() => commands(first="commands"), "sbin/lepus")
  rejects(
    () => commands(extra=[entry("usr/bin/lab", 0o100755, "commands", 5)]),
    "command paths",
  )
  rejects(
    () => commands(extra=[entry("other", 0o100755, "", 1, links=2)]),
    "sbin/lepus",
  )
}

///|
test "device dependencies retain their payload, mode, links and license" {
  let loader = "ld-musl-aarch64.so.1\u0000"
  let license = "usr/share/licenses/moonnetlink/LICENSE"
  let expected = @shared.new_system()
  @shared.expect_file(expected, "/sbin/nft", 0o100755, b"nft")
  @shared.expect_file(
    expected,
    "/lib/libc.musl-aarch64.so.1",
    0o120777,
    @utf8.encode(loader),
  )
  @shared.expect_file(expected, "/" + license, 0o100644, b"notice")
  system_files(expected)
  rejects(() => system_files(expected, program="fixture"), "wrong payload")
  rejects(() => system_files(expected, mode=0o120777), "sbin/nft")
  rejects(() => system_files(expected, links=2), "sbin/nft")
  rejects(() => system_files(expected, link="other"), "wrong payload")
  let missing = () => system_files(expected, notice=None)
  rejects(missing, "missing")
  rejects(missing, "LICENSE")
  rejects(() => system_files(expected, notice=Some("")), "wrong payload")
  rejects(
    () => system_files(expected, extra=[entry("other", 0o100644, "", 1)]),
    "shared system inode",
  )
  for
    extra in [
      entry("usr/lib/libssl.so.3", 0o100644, "", 4),
      entry("opt/tool", 0o100755, "fixture", 4),
      entry("etc/hidden", 0o100644, "\u007fELF", 4),
    ] {
    rejects(
      () => system_files(expected, extra=[extra]),
      "unexpected system file",
    )
  }
}

///|
test "size accounting counts linked bytes once and rejects a repeated payload" {
  fn sizes(first : String) -> Json raise {
    @shared.sizes(
      @shared.open_archive(
        newc([
          entry("init", 0o100755, first, 1, links=2),
          entry("sbin/init", 0o100755, "init", 1, links=2),
        ]),
      ),
    )
  }
  assert_eq(sizes(""), {
    "files": 2,
    "inodes": 1,
    "payload": 4,
    "web": 0,
    "nft": 0,
  })
  rejects(() => sizes("init"), "duplicate hard link payload")
}

///|
test "TF label follows the stripped application across hard links" {
  let label = "dev-ba7816bf8f01cfea\n"
  assert_eq(label_check(label), label.trim().to_owned())
  rejects(() => label_check(label, body="abcd"), "does not match")
  rejects(() => label_check(label, mode=0o100644), "writable")
  for
    bad in [
      "",
      label + "extra",
      label + "\n",
      "bad/" + label,
      "x".repeat(21) + label,
    ] {
    rejects(() => label_check(bad), "invalid TF build")
  }
}
