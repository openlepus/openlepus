///|
pub async fn check_catalog(
  a : @shared.Archive,
  profile : String,
  program : String,
  legacy : Bool,
  template? : @shared.SystemFiles,
) -> Unit {
  let commands = ["/sbin/lepus"]
  let catalog = @fs.read_text(
    root + "/apps/network/command_catalog/" + profile + "/help.tsv",
  )
  for row in catalog.trim().split("\n") {
    let program = row.split("\t").to_array()[0].to_owned()
    let admin = program
      is ("network"
      | "manager"
      | "dhcpd"
      | "dnsd"
      | "httpd"
      | "ntpd"
      | "service")
    commands.push((if admin { "/sbin/" } else { "/bin/" }) + program)
  }
  @shared.check_commands(
    a,
    commands,
    load(
      if profile == "production" {
        "aarch64/lepus"
      } else {
        "aarch64/lepus-" + profile
      },
    ),
    load("aarch64/" + program),
    legacy,
  )
  let packages = [
    ("musl", "lib/ld-musl-aarch64.so.1", "/lib/ld-musl-aarch64.so.1"),
    ("nftables", "usr/sbin/nft", "/sbin/nft"),
    ("nftables", "usr/lib/libnftables.so.1.1.0", "/usr/lib/libnftables.so.1"),
    ("gmp", "usr/lib/libgmp.so.10.5.0", "/usr/lib/libgmp.so.10"),
    ("jansson", "usr/lib/libjansson.so.4.14.1", "/usr/lib/libjansson.so.4"),
    ("libmnl", "usr/lib/libmnl.so.0.2.0", "/usr/lib/libmnl.so.0"),
    ("libncursesw", "usr/lib/libncursesw.so.6.5", "/usr/lib/libncursesw.so.6"),
    ("libnftnl", "usr/lib/libnftnl.so.11.6.0", "/usr/lib/libnftnl.so.11"),
    ("readline", "usr/lib/libreadline.so.8.3", "/usr/lib/libreadline.so.8"),
  ]
  if legacy {
    packages.append([
      ("openssl", "usr/bin/openssl", "/usr/bin/openssl"),
      ("libcrypto3", "usr/lib/libcrypto.so.3", "/usr/lib/libcrypto.so.3"),
      ("libssl3", "usr/lib/libssl.so.3", "/usr/lib/libssl.so.3"),
    ])
  }
  let expected = @shared.new_system()
  let pins = @fs.read_text(root + "/platform/linux/lab.sha256")
  for (pkg, source, target) in packages {
    let found = []
    for line in pins.trim().split("\n") {
      if line.split("  ").to_array() is [sha, file] &&
        file.has_prefix(pkg + "-") {
        found.push((sha.to_owned(), file.to_owned()))
      }
    }
    guard found is [(digest, file)] &&
      !file.contains("/") &&
      file.has_suffix(".apk") else {
      fail("missing pin " + pkg)
    }
    let path = artifact("apk/" + file)
    assert_eq(@hex.encode(@sha256.sum256(@fs.read_binary(path))), digest)
    let data = @process.run(
      "tar",
      ["--warning=no-unknown-keyword", "-ixOzf", path, source],
      stdout=Collect,
      accepted_exit_code=c => c == 0,
    ).stdout_binary()
    assert_false(data.is_empty())
    @shared.expect_file(expected, target, 0o100755, data)
  }
  @shared.expect_file(
    expected,
    "/usr/share/licenses/moonnetlink/LICENSE",
    0o100644,
    @fs.read_binary(root + "/third_party/moonnetlink/LICENSE"),
  )
  @shared.expect_file(
    expected, "/lib/libc.musl-aarch64.so.1", 0o120777, b"ld-musl-aarch64.so.1\x00",
  )
  @shared.check_system(a, expected, commands)
  if template is Some(files) {
    @shared.check_template(a, expected, commands, files)
  }
}
