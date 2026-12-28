///|
/// Keep PID 1 and the kernel bootable, but make the management entry
/// unavailable. Recompute the archive digest to reach the trial watchdog.
async fn without_manager(dir : String, payload : Bytes, start : Int32) -> Bytes {
  let path = dir + "/missing"
  @fs.write_binary(path, archive("test-2"))
  let name = if reference { "router" } else { "sbin/manager" }
  let tree = dir + "/missing-root"
  @fs.mkdir(tree)
  ignore(run("cpio", ["-id", "--quiet", "-F", path], cwd=tree))
  @fs.remove(tree + "/" + name)
  let root = dir + "/missing.sqfs"
  ignore(
    run("mksquashfs", [
      tree, root, "-noappend", "-no-progress", "-all-root", "-comp", "zstd", "-b",
      "128K", "-p", "dev/console c 600 0 0 5 1",
    ]),
  )
  let data = @fs.read_binary(root)
  let n = data.length()
  let size = Bytes::from_array([
    n.to_byte(),
    (n >> 8).to_byte(),
    (n >> 16).to_byte(),
    (n >> 24).to_byte(),
  ])
  @lab.join_bytes([
    payload[:8].to_owned(),
    size,
    payload[12:64].to_owned(),
    if direct {
      @sha256.sum256(data)
    } else {
      payload[64:96].to_owned()
    },
    payload[96:start].to_owned(),
    data,
  ])
}

///|
async fn fallback(kind : String) -> Unit {
  if !enabled(
      !install &&
      (direct || kind is ("interrupted" | "invalid" | "unavailable")),
      "installed firmware",
    ) {
    return
  }
  let lane : @lab.Topology = if kind == "unavailable" {
    Background
  } else {
    Routing
  }
  board(lane~, b => {
    b.seed(false)
    let raw = @fs.read_binary(image("test-2.olst"))
    let original = raw[256:].to_owned()
    let n = u32(original, 4)
    let offset = 512 + (n + 511) / 512 * 512
    let data = match kind {
      "archive" => flip(original, original.length() - 1)
      "invalid" =>
        @lab.join_bytes([
          original[:512].to_owned(),
          Bytes::make(512, 0),
          original[1024:].to_owned(),
        ])
      "unavailable" => without_manager(b.dir, original, offset)
      "interrupted" => original[:4096].to_owned()
      _ => original
    }
    patch(b.disk, slot_b, data)
    if kind == "reset" {
      patch(b.disk, 4096, b"BOK!")
      patch(b.disk, 4608, b"AOK!")
    } else if kind != "interrupted" {
      patch(b.disk, 4608, if kind == "bad request" { b"XOK!" } else { b"BOK!" })
    }
    if direct {
      b.history(true)
    }
    let mut vm = b.boot("router")
    if kind == "reset" {
      ignore(vm.until(selected("A", 1)))
      ignore(vm.until("routing ready"))
      vm.machine.stop()
      vm = b.boot("router")
    } else if kind != "interrupted" && kind != "bad request" {
      ignore(
        vm.until(
          if direct {
            "checking slot B trial=1"
          } else {
            selected("B", 1)
          },
        ),
      )
    }
    if direct && kind is ("invalid" | "archive") {
      let kernel = kind == "invalid"
      let digest = @sha256.sum256(
        if kernel {
          data[512:512 + n].to_owned()
        } else {
          data[offset:].to_owned()
        },
      )
      let expected = if kernel {
        data[32:64].to_owned()
      } else {
        data[64:96].to_owned()
      }
      assert_not_eq(digest, expected)
      assert_true(
        vm
        .until(@hex.encode(digest) + " != " + @hex.encode(expected))
        .contains("sha256 for "),
      )
      ignore(vm.until("OpenLepus EFI: failed slot B"))
    }
    if kind == "unavailable" {
      assert_true(vm.until("status=127").contains("init: reaped "))
      ignore(vm.until("init: unconfirmed trial expired", timeout=120000))
    }
    ignore(vm.until(selected(if kind == "reset" { "B" } else { "A" }, 0)))
    ignore(vm.until("routing ready"))
    let client = b.boot("client")
    ignore(client.until("gateway=10.42.7.1 "))
    assert_eq(region(b.disk, 4608, 4), Bytes::make(4, 0))
    if direct {
      vm.machine.stop()
      b.history(false)
    }
  })
}

///|
async test "firmware fallback after interrupted" {
  fallback("interrupted")
}

///|
async test "firmware fallback after invalid" {
  fallback("invalid")
}

///|
async test "firmware fallback after unavailable" {
  fallback("unavailable")
}

///|
async test "firmware fallback after reset" {
  fallback("reset")
}

///|
async test "firmware fallback after bad request" {
  fallback("bad request")
}

///|
async test "firmware fallback after archive" {
  fallback("archive")
}
