///|
async fn run(program : String, args : Array[String]) -> Unit {
  ignore(
    @process.run(program, args, cwd=@lab.root, accepted_exit_code=c => c == 0),
  )
}

///|
/// Verify the reference client before extracting just its executable.
/// Never add the package to the shared ARM64 userspace or lab archives.
async fn client(dir : String) -> String {
  guard @fs.read_text("../client.sha256")
    .trim()
    .to_owned()
    .split(" ")
    .filter(x => !x.is_empty())
    .to_array()
    is [digest, name] else {
    fail("invalid client pin")
  }
  let apk = dir + "/client.apk"
  run("moon", [
    "run",
    "tools/build.mbtx",
    "--",
    "fetch",
    apk,
    digest.to_owned(),
    "https://dl-cdn.alpinelinux.org/alpine/v3.23/main/aarch64/" +
    name.to_owned(),
  ])
  run("tar", [
    "--warning=no-unknown-keyword", "-ixzf", apk, "-C", dir, "--no-same-owner", "bin/busybox",
  ])
  "file /bin/busybox " +
  dir +
  "/bin/busybox 0755 0 0\nslink /bin/sh busybox 0777 0 0\n"
}

///|
async test "BusyBox ntpd accepts the LAN clock after positive and negative correction" {
  @lab.isolated(timeout=270000, (_, dir) => {
    let list = dir + "/observer.list"
    @fs.write_text(
      list,
      client(dir) + "file /probe tests/compatibility/ntp.sh 0755 0 0\n",
    )
    run("moon", ["run", "tools/run.mbtx", "--", "ntp", "--probe-list", list])
    let log = @fs.read_text(list + ".log")
    assert_eq(log.split("NTPTEST reference accepted").to_array().length(), 3)
  })
}

///|
async test "BusyBox udhcpc accepts the address, route and DNS offered by OpenLepus" {
  @lab.isolated(timeout=90000, (group, dir) => {
    let list = dir + "/client.list"
    let image = dir + "/client.cpio"
    let loader = @lab.artifact("lab/lib/ld-musl-aarch64.so.1")
    @fs.write_text(
      list,
      (
        #|dir /bin 0755 0 0
        #|dir /dev 0755 0 0
        #|dir /proc 0555 0 0
        #|dir /lib 0755 0 0
        #|nod /dev/console 0600 0 0 c 5 1
        #|file /init tests/compatibility/dhcp.sh 0755 0 0
        #|slink /lib/libc.musl-aarch64.so.1 ld-musl-aarch64.so.1 0777 0 0
        #|
      ) +
      "file /lib/ld-musl-aarch64.so.1 " +
      loader +
      " 0755 0 0\n" +
      client(dir),
    )
    run(@lab.artifact("kernel/out/usr/gen_init_cpio"), [
      "-t", "0", "-o", image, list,
    ])
    let router = @lab.qemu(
      @lab.wired_image(dir, services="native"),
      "OPENLEPUS_ROLE=router OPENLEPUS_WAN=eth1 OPENLEPUS_LAN=eth0 OPENLEPUS_SERVICES=native mac80211_hwsim.radios=0",
    )
    @lab.state_disk(router, dir)
    @lab.link(
      router,
      "wan",
      "11:01",
      "server=on,addr.type=unix,addr.path=" + dir + "/wan",
    )
    let link = "addr.type=unix,addr.path=" + dir + "/lan"
    @lab.link(router, "lan", "12:01", "server=on," + link)
    let server = @lab.console(group, router)
    defer @async.protect_from_cancel(() => server.machine.stop())
    ignore(server.until("routing ready wan=eth1 lan=eth0"))
    let args = @lab.qemu(image, "mac80211_hwsim.radios=0")
    @lab.link(args, "lan", "03:02", "server=off," + link)
    let peer = @lab.console(group, args)
    defer @async.protect_from_cancel(() => peer.machine.stop())
    ignore(peer.until("^DHCP reference accepted$", timeout=20000))
  })
}
