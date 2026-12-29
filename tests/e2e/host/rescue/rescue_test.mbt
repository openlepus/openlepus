///|
async fn media_disk(path : String, kind : String) -> Unit {
  if kind is ("old" | "damaged" | "recognized") {
    @lab.damaged_disk(path)
  } else {
    let size = match kind {
      "large" => "1T"
      "small" => "1M"
      _ => "145M"
    }
    ignore(
      @process.run("truncate", ["-s", size, path], accepted_exit_code=c => {
        c == 0
      }),
    )
  }
  let disk = @fs.open(path, mode=WriteOnly, create_mode=OpenExisting)
  defer disk.close()
  match kind {
    "middle" => disk.at(76021760L).write(b"\x01")
    "tail" => disk.at(152043519L).write(b"\x01")
    "incomplete" => disk.at(5632L).write(b"OLRC-install")
    "old" => disk.at(5120L).write(b"MNR2virt-a64")
    "recognized" =>
      disk.at(101711872L).write(b"OLST\x00\x02\x00\x00\x00\x02\x00\x00virt-a64")
    _ => ()
  }
}

///|
fn rescue_args(fallback : String) -> Array[String] raise {
  let efi = @env.get_env_var("OPENLEPUS_RESCUE_FIRMWARE").unwrap_or(
    @env.get_env_var("OPENLEPUS_EFI").unwrap_or(""),
  )
  guard efi != "" else { fail("Set OPENLEPUS_RESCUE_FIRMWARE") }
  let app = @env.get_env_var("OPENLEPUS_DIRECT_EFI").unwrap_or(
    @lab.artifact(fallback + ".efi"),
  )
  [
    "-machine", "virt,acpi=off", "-cpu", "cortex-a57", "-accel", "tcg", "-m", "512",
    "-nodefaults", "-display", "none", "-serial", "stdio", "-monitor", "none", "-no-reboot",
    "-bios", efi, "-kernel", app, "-device", "virtio-rng-device",
  ]
}

///|
async test "writable EFI Rescue rejects two distinct dedicated adapters" {
  if @env.get_env_var("OPENLEPUS_RESCUE_DEDICATED").unwrap_or("") != "1" {
    return
  }
  let args = rescue_args("recovery")
  for name in ["first", "second"] {
    args.append([
      "-netdev",
      "user,id=" + name + ",restrict=on",
      "-device",
      "virtio-net-device,netdev=" + name + ",mac=52:54:00:00:03:01",
    ])
  }
  @async.with_timeout(30000, () => {
    let result = @process.run(
      "qemu-system-aarch64",
      args,
      cwd=@lab.root,
      stdout=Collect,
      accepted_exit_code=_ => true,
    )
    let text = @utf8.decode_lossy(result.stdout_binary())
    assert_true(text.contains("SNP adapter selection failed"))
    for s in ["SNP initialized", "lwIP listening", "Linux version"] {
      assert_false(text.contains(s))
    }
  })
}

///|
/// QEMU hostfwd exposes the loopback source port to lwIP. The browser can
/// reuse it while Rescue still has the previous connection in TIME_WAIT.
/// Select a fresh port before forwarding any bytes, never replay a request.
async fn fresh_connection(
  target : @socket.Addr,
  claim : (UInt16) -> Bool,
) -> @socket.Tcp {
  for _ in 0..<8 {
    let upstream = @socket.Tcp::connect(target)
    if claim(upstream.local_addr().port) {
      return upstream
    }
    upstream.close()
  }
  fail("no fresh Rescue loopback port")
}

///|
async fn browser_port(group : @async.TaskGroup, port : String) -> String {
  let target = @socket.Addr::parse("127.0.0.1:" + port)
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  let used : Set[UInt16] = Set([])
  group.spawn_bg(no_wait=true, () => {
    defer server.close()
    server.run_forever(
      client => {
        defer client.close()
        guard client.peek() is Some(_) else { return }
        let upstream = fresh_connection(target, candidate => {
          used.insert_and_check(candidate)
        })
        defer upstream.close()
        @async.any([
          () => upstream.write_reader(client),
          () => client.write_reader(upstream),
        ])
      },
      max_connections=16,
    )
  })
  server.local_addr().port.to_string()
}

///|
async test "a reused Rescue port receives no scan request" {
  @async.with_timeout(3000, () => {
    let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    let mut attempts = 0
    let client = fresh_connection(server.local_addr(), _ => {
      attempts += 1
      attempts > 1
    })
    defer client.close()
    let request = b"POST /en/check HTTP/1.1\r\n\r\n"
    client.write(request)
    let old = server.accept()
    defer old.close()
    assert_eq(old.read(), None)
    let fresh = server.accept()
    defer fresh.close()
    assert_eq(fresh.read_exactly(request.length()), request)
  })
}

///|
async fn standalone(kind : String, state : String) -> Unit {
  let dedicated = @env.get_env_var("OPENLEPUS_RESCUE_DEDICATED").unwrap_or("") ==
    "1"
  if !dedicated && kind == "incomplete" {
    return
  }
  @lab.isolated(topology=Exclusive, timeout=75000, (g, dir) => {
    let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer listener.close()
    let args = rescue_args("rescue")
    args.append([
      "-qmp",
      "tcp:127.0.0.1:" + listener.local_addr().port.to_string(),
      "-netdev",
      "user,id=lan,restrict=on,hostfwd=tcp:127.0.0.1:0-10.0.2.15:80",
      "-device",
      "virtio-net-device,netdev=lan" +
      (if dedicated { ",mac=52:54:00:00:03:01" } else { "" }),
    ])
    let kinds = match kind {
      "missing" => []
      "multiple" => ["blank", "blank"]
      _ => [kind]
    }
    for i, media in kinds {
      let path = dir + "/" + i.to_string() + ".img"
      media_disk(path, media)
      let file = if media == "read-failure" {
        "file.driver=blkdebug,file.image.driver=file,file.image.filename=" +
        path +
        ",file.inject-error.0.event=read_aio,file.inject-error.0.iotype=read,file.inject-error.0.errno=5,file.inject-error.0.sector=10"
      } else {
        "file=" + path
      }
      let id = "d" + i.to_string()
      args.append([
        "-drive",
        "if=none,id=" + id + "," + file + ",format=raw,readonly=on",
        "-device",
        "virtio-blk-device,drive=" + id,
      ])
    }
    let mut bad = false
    let vm = @lab.console(g, args, on_line=line => {
      if ["Starting kernel", "Linux version", "panic", "assertion"].any(s => {
          line.contains(s)
        }) {
        bad = true
      }
    })
    defer @async.protect_from_cancel(() => vm.machine.stop())
    let qmp = @lab.MediaMonitor::accept(listener)
    defer qmp.close()
    let port = browser_port(g, qmp.forwarded_port(80))
    ignore(vm.until("lwIP listening", timeout=30000))
    let initial = qmp.read(!kinds.is_empty(), count=kinds.length())
    assert_true(initial < 1048576L)
    let extra = {
      "OPENLEPUS_MEDIA": state,
      "OPENLEPUS_DISK": kind,
      "OPENLEPUS_SHOTS": if @env.get_env_var("RESCUE_SCREENSHOTS") is Some(_) {
        @lab.artifact("rescue-")
      } else {
        ""
      },
    }
    if kind == "missing" {
      for path in ["mark.webp", "app.js"] {
        let bytes = if path == "app.js" {
          @lab.load("rescue-diagnostics.js")
        } else {
          @fs.read_binary(@lab.root + "/apps/dashboard/public/" + path)
        }
        assert_true(!bytes.is_empty())
        let wire = if path == "app.js" {
          @lab.load("rescue-app.js.gz")
        } else {
          bytes
        }
        assert_true(wire.length() > 0 && wire.length() <= 16000)
        extra["OPENLEPUS_" + path] = @hex.encode(bytes)
      }
    }
    @lab.run_browser(
      g,
      [
        "run", "routing", "--target", "js", "--deny-warn", "--", "standalone", port,
        "54000",
      ],
      extra,
      (path, cmd) => {
        assert_eq(path, "/routing")
        match cmd {
          "pause" | "resume" => ignore(qmp.read(true, pause=cmd == "pause"))
          "unchanged" => assert_eq(qmp.read(true), initial)
          "read" => return qmp.read(true).to_string()
          "scanned" =>
            assert_true(
              qmp.read(true) - initial >=
              (if kind == "blank" { 145L } else { 72L }) * 1048576L,
            )
          _ => fail("unknown media command")
        }
        ""
      },
    )
    assert_false(bad)
  })
}

///|
async test "standalone EFI Rescue with missing" {
  standalone("missing", "missing")
}

///|
async test "standalone EFI Rescue with read-failure" {
  standalone("read-failure", "unreadable")
}

///|
async test "standalone EFI Rescue with blank" {
  standalone("blank", "blank")
}

///|
async test "standalone EFI Rescue with damaged" {
  standalone("damaged", "damaged")
}

///|
async test "standalone EFI Rescue with recognized" {
  standalone("recognized", "recognized")
}

///|
async test "standalone EFI Rescue with large" {
  standalone("large", "unsupported")
}

///|
async test "standalone EFI Rescue with middle" {
  standalone("middle", "unsupported")
}

///|
async test "standalone EFI Rescue with small" {
  standalone("small", "unsupported")
}

///|
async test "standalone EFI Rescue with tail" {
  standalone("tail", "unsupported")
}

///|
async test "standalone EFI Rescue with old" {
  standalone("old", "unsupported")
}

///|
async test "standalone EFI Rescue with multiple" {
  standalone("multiple", "multiple")
}

///|
async test "standalone EFI Rescue with incomplete" {
  standalone("incomplete", "incomplete")
}
