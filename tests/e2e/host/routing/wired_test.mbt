///|
let slot : @async.Mutex = @async.Mutex()

///|
fn profile() -> String raise {
  guard @env.get_env_var("OPENLEPUS_EFI").unwrap_or("") == "" &&
    @env.get_env_var("OPENLEPUS_DIRECT_EFI").unwrap_or("") == "" else {
    fail("Use the firmware suite for installed images")
  }
  let name = @env.get_env_var("OPENLEPUS_SERVICES").unwrap_or("combined")
  guard name is ("combined" | "split" | "native" | "dhcp" | "dns") else {
    fail("unknown service profile")
  }
  name
}

///|
async fn wired_image(
  dir : String,
  image~ : String = "wired/boot.cpio",
) -> String {
  let base = @lab.artifact(image)
  let workers = match profile() {
    "dhcp" => ["dhcp"]
    "dns" => ["dns"]
    "native" => ["dhcp", "dns"]
    _ => return base
  }
  let buf = @buffer.Buffer()
  buf.write_bytesview(@fs.read_binary(base))
  for worker in workers {
    buf.write_bytesview(@lab.load(worker + ".cpio"))
  }
  let path = dir + "/services.cpio"
  @fs.write_binary(path, buf.to_bytes())
  path
}

///|
fn qemu(image : String, cmd : String) -> Array[String] {
  [
    "-machine",
    "virt,accel=tcg",
    "-cpu",
    "cortex-a57",
    "-m",
    "256M",
    "-nodefaults",
    "-no-user-config",
    "-display",
    "none",
    "-monitor",
    "none",
    "-serial",
    "stdio",
    "-device",
    "virtio-rng-device",
    "-kernel",
    @lab.artifact("kernel/out/arch/arm64/boot/Image"),
    "-initrd",
    image,
    "-append",
    "console=ttyAMA0 earlycon=pl011,0x09000000 rdinit=/init " + cmd,
  ]
}

///|
fn link(
  args : Array[String],
  name : String,
  mac : String,
  endpoint : String,
  control~ : Bool = false,
) -> Unit {
  args.append([
    "-netdev",
    "stream,id=" + name + "," + endpoint,
    "-device",
    "virtio-net-device,netdev=" +
    name +
    ",mac=52:54:00:00:" +
    mac +
    (if control { ",id=port-" + name } else { "" }),
  ])
}

///|
async fn boot_wired(
  group : @async.TaskGroup,
  dir : String,
  missing~ : Bool = false,
  reversed~ : Bool = false,
  peer? : UInt16,
) -> @lab.Machine {
  let cpus = @env.get_env_var("OPENLEPUS_ROUTER_CPUS").unwrap_or("1")
  guard cpus is ("1" | "2" | "3" | "4") else {
    fail("invalid router CPU count")
  }
  let ports = if reversed {
    "OPENLEPUS_WAN=eth0 OPENLEPUS_LAN=eth1"
  } else {
    "OPENLEPUS_WAN=eth1 OPENLEPUS_LAN=eth0"
  }
  let services = if profile() == "combined" {
    ""
  } else {
    " OPENLEPUS_SERVICES=" + profile()
  }
  let args = qemu(
    wired_image(dir),
    "OPENLEPUS_ROLE=router mac80211_hwsim.radios=0 " + ports + services,
  )
  args.append(["-smp", cpus])
  let unix = "server=on,addr.type=unix,addr.path=" + dir + "/"
  if reversed {
    link(args, "lan", "21:01", unix + "lan")
    link(args, "wan", "22:01", unix + "wan")
  } else {
    link(args, "wan", "11:01", unix + "wan")
    let endpoint = match peer {
      None => unix + "lan"
      Some(port) =>
        "server=off,addr.type=inet,addr.host=127.0.0.1,addr.port=\{port}"
    }
    link(args, "lan", "12:01", endpoint)
  }
  if !missing {
    state_disk(args, dir)
  }
  @lab.launch(group, "qemu-system-aarch64", args)
}

///|
async fn serial(vm : @lab.Machine) -> String {
  guard vm.child.stdout.text.read_line() is Some(line) else {
    fail("unexpected guest EOF")
  }
  line.trim_end().to_owned()
}

///|
async fn ready(vm : @lab.Machine, expected : String) -> Unit {
  while serial(vm) != expected {
    ()
  }
}

///|
async fn isolated(run : async (@async.TaskGroup, String) -> Unit) -> Unit {
  slot.acquire()
  defer slot.release()
  let dir = @fs.tmpdir(prefix="openlepus-routing-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  @async.with_timeout(45000, () => {
    @async.with_task_group(group => run(group, dir))
  })
}

///|
async test "wired device retries a missing settings disk without using the root directory" {
  isolated((group, dir) => {
    let router = boot_wired(group, dir, missing=true)
    defer @async.protect_from_cancel(() => router.stop())
    let mut starts = 0
    let mut first = None
    let mut reaped = false
    for ;; {
      let line = serial(router)
      if line == "startup owner" {
        starts += 1
      }
      for marker in ["startup settings", "routing ready", "settings committed"] {
        assert_false(line.has_prefix(marker), msg=marker)
      }
      if line.strip_prefix("init: owner pid=") is Some(pid) {
        let current = @string.parse_int(pid)
        match first {
          None => first = Some(current)
          Some(old) => {
            assert_true(reaped && current != old)
            break
          }
        }
      } else if first is Some(pid) &&
        line.strip_prefix("init: reaped pid=\{pid} status=") is Some(status) {
        assert_true(@string.parse_int(status) > 0)
        assert_eq(starts, 1)
        reaped = true
      }
    }
  })
}

///|
/// Seed only read-only media. A non-default pool proves that the guest
/// read the mounted settings rather than falling back to its defaults.
async fn state_disk(
  args : Array[String],
  dir : String,
  ro~ : Bool = false,
) -> Unit {
  let disk = dir + "/state.img"
  let mk = ["-q", "-F"]
  if ro {
    let seed = dir + "/seed"
    @fs.mkdir(seed)
    @fs.write_text(
      seed + "/settings",
      (
        #|{"wan_mode":"Static","wan":"192.0.2.2","wan_prefix":24,"gateway":"192.0.2.1","resolver":"192.0.2.1","lan":"10.42.0.1","lan_prefix":24,"first":"10.42.0.100","last":"10.42.0.141","allow_http":true}
      ),
    )
    mk.append(["-d", seed])
  }
  mk.append([disk, "24M"])
  ignore(@process.run("mkfs.ext4", mk, accepted_exit_code=c => c == 0))
  args.append([
    "-drive",
    "file=" +
    disk +
    ",format=raw,if=none,id=state" +
    (if ro { ",readonly=on" } else { "" }),
    "-device",
    "virtio-blk-device,drive=state",
  ])
}
