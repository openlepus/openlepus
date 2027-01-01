///|
pub fn hardware_layout(data : Bytes) -> Array[String] raise {
  let list = @shared.open_archive(data).paths()
  for name in ["init", "etc/lepus-layout", "sbin/lepus", "sbin"] {
    assert_true(list.contains(name))
  }
  assert_true(list.search("sbin").unwrap() < list.search("sbin/lepus").unwrap())
  for
    name in [
      "sbin/nft", "usr/sbin/nft", "router", "network", "lab", "observer", "usr/sbin/dnsmasq",
    ] {
    assert_false(list.contains(name))
  }
  assert_false(list.any(name => name.has_prefix("usr/sbin/lepus-")))
  list
}

///|
pub async fn production(
  dir : String,
  identity : String,
  program : String,
  tf~ : Bool = false,
) -> Unit {
  async fn run(cmd : String, args : Array[String]) -> Bytes {
    @process.run(cmd, args, cwd=dir, stdout=Collect, accepted_exit_code=c => {
      c == 0
    }).stdout_binary()
  }
  let data = load(identity + "/boot.cpio")
  let entries = hardware_layout(data)
  let archive = @shared.open_archive(data)
  assert_eq(entries.contains("etc/tf-operations"), tf)
  assert_eq(entries.contains("etc/tf-local"), tf)
  let page = if tf { "tf" } else { "router" }
  let pages = entries.filter(n => n.has_prefix("www/") && n.has_suffix(".html"))
  pages.sort()
  assert_eq(pages, ["www/" + page + "-en.html", "www/" + page + "-zh-CN.html"])
  if !tf {
    check_catalog(archive, "production", program, false)
  }
  assert_eq(@shared.audit(archive), [])
  for name in entries {
    assert_false(
      [
        "dnsmasq", "lab", "observer", "hostapd", "nginx", "admin.conf", "https-trace",
      ].any(s => name == s || name.has_suffix("/" + s)),
    )
  }
  assert_false(entries.contains("bin/lsh"))
  let links = [
    "sbin/lepus", "sbin/network", "sbin/manager", "sbin/httpd", "sbin/dhcpd", "sbin/dnsd",
    "sbin/ntpd",
  ]
  ignore(
    run(
      "cpio",
      [
        "-id",
        "--quiet",
        "-F",
        artifact(identity + "/boot.cpio"),
        ..links,
        "init",
        "sbin/init",
        "etc/lepus-layout",
      ],
    ),
  )
  async fn inode(file : String) {
    run("stat", ["-c", "%d:%i", dir + "/" + file])
  }
  for name in links {
    assert_true(inode(name) == inode("sbin/lepus"))
  }
  assert_true(inode("init") == inode("sbin/init"))
  assert_true(@fs.read_binary(dir + "/sbin/lepus") == load("aarch64/lepus"))
  assert_true(@fs.read_binary(dir + "/init") == load("aarch64/" + program))
  assert_true(@fs.read_binary(dir + "/etc/lepus-layout") == b"board\n")
  assert_eq(data.find(b"watchdog lab:") is Some(_), program == "watchdog-init")
}
