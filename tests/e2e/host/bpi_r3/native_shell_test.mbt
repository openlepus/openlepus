///|
async test "native diagnostics survive a manager crash and Web recovers" {
  board(
    b => {
      let previous = b.log.manager
      assert_false(previous.is_empty())
      b.log.expected = previous
      b.enter()
      ignore(b.expect(["FAULT-INJECT MANAGER PAUSED"], timeout=30000))
      ignore(
        b.command(
          "service status",
          "Controller observation: current",
          timeout=6000,
        ),
      )
      ignore(
        b.expect(["FAULT-INJECT MANAGER SIGKILL delivered"], timeout=30000),
      )
      let next = b.child_pid("init: started pid=")
      assert_true(next != previous)
      ignore(b.command("service status", "Controller observation: current"))
      b.web()
      b.send("exit")
    },
    fixture="native-manager-fault",
    web=true,
  )
}

///|
async test "native UART opens a fresh session after the shell is killed" {
  board(
    b => {
      b.enter()
      ignore(b.expect(["FAULT-INJECT SIGKILL delivered"], timeout=30000))
      ignore(b.child_pid("init: serial rescue pid="))
      b.enter()
      ignore(b.command("uptime", "Uptime: "))
      b.send("exit")
    },
    fixture="native-shell-fault",
  )
}

///|
async test "ARM64 maintenance image executes diagnostic hard links and rejects forged roles" {
  board(
    b => ignore(b.expect(["DIRECT-ENTRY: PASS"], timeout=30000)),
    fixture="diagnostic-entry-guest",
  )
}

///|
async test "native console fails closed when its shell link is broken" {
  board(
    b => {
      let child = b.child_pid("init: serial rescue pid=")
      ignore(
        b.expect(["init: reaped pid=" + child + " status=127"], timeout=15000),
      )
      b.send("echo OPENLEPUS_UNEXPECTED_SHELL")
      @async.sleep(3000)
      for
        text in [
          "login: ", "lepus> ", "/ # ", "~ # ", "\nOPENLEPUS_UNEXPECTED_SHELL",
        ] {
        assert_false(b.log.uart.contains(text))
      }
      b.web()
    },
    fixture="missing",
    web=true,
  )
}

///|
async test "native UART enters the shared ELF directly and clears history on exit and requires a fresh session after Ctrl+D" {
  let archive = @shared.open_archive(@lab.load(profile + "/boot.cpio"))
  @lab.check_catalog(archive, "maintenance", "board-init", false)
  let list = archive.paths()
  for name in ["init", "etc/lepus-layout", "sbin/lepus", "sbin", "sbin/nft"] {
    assert_true(list.contains(name))
  }
  assert_true(list.search("sbin").unwrap() < list.search("sbin/nft").unwrap())
  for
    name in [
      "usr/sbin/nft", "router", "network", "lab", "observer", "usr/sbin/dnsmasq",
      "bin/lepus-shell", "bin/lepus-login", "bin/login", "bin/busybox", "etc/lepus-serial-credential",
      "bin/sh", "sbin/serial-rescue",
    ] {
    assert_false(list.contains(name))
  }
  assert_false(list.any(name => name.has_prefix("usr/sbin/lepus-")))
  let dir = @fs.tmpdir(prefix="r3-links-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  let links = ["bin/lsh", "bin/uptime", "bin/cat", "sbin/service"]
  ignore(
    run(
      "cpio",
      [
        "-id",
        "--quiet",
        "-F",
        @lab.artifact(profile + "/boot.cpio"),
        ..links,
        "sbin/lepus",
        "init",
        "sbin/init",
      ],
      cwd=dir,
    ),
  )
  async fn inode(file : String) {
    run("stat", ["-c", "%d:%i", dir + "/" + file])
  }
  for name in links {
    assert_true(inode(name) == inode("sbin/lepus"))
  }
  assert_true(inode("init") == inode("sbin/init"))
  assert_true(
    @fs.read_binary(dir + "/sbin/lepus") ==
    @lab.load("aarch64/lepus-maintenance"),
  )
  board(b => {
    b.enter()
    let status = b.command("status", "Memory total: ")
    assert_true(
      status.contains("Executable: /bin/lsh") && status.contains(" bytes"),
    )
    for cmd in ["up\t", "\u001b[A"] {
      assert_true(b.command(cmd, "Uptime: ").contains(" s"))
    }
    ignore(b.command("ss\t", "PROTO\tADDRESS\tPORT"))
    ignore(b.command("discard\u0003status", "Memory total: "))
    ignore(b.command("service status", "Controller observation: current"))
    assert_true(b.command("logs", "Network: ").contains("stale="))
    ignore(b.command("sh", "Unsupported command", timeout=5000))
    b.send("exit")
    ignore(b.child_pid("init: serial rescue pid="))
    b.enter()
    b.send("\u001b[A")
    ignore(b.expect(["\n\r\u001b[Klepus> "], timeout=5000))
    ignore(b.command("uptime", "Uptime: "))
    // Exercise EOF in the replacement shell on the same unmodified card.
    b.send("\u0004")
    ignore(b.child_pid("init: serial rescue pid="))
    b.enter()
    ignore(b.command("uptime", "Uptime: "))
    b.send("exit")
  })
}
