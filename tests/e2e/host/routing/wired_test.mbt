///|
let slot : @async.Mutex = @async.Mutex()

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
  let services = if @lab.profile() == "combined" {
    ""
  } else {
    " OPENLEPUS_SERVICES=" + @lab.profile()
  }
  let args = @lab.qemu(
    @lab.wired_image(dir),
    "OPENLEPUS_ROLE=router mac80211_hwsim.radios=0 " + ports + services,
  )
  args.append(["-smp", cpus])
  let unix = "server=on,addr.type=unix,addr.path=" + dir + "/"
  if reversed {
    @lab.link(args, "lan", "21:01", unix + "lan")
    @lab.link(args, "wan", "22:01", unix + "wan")
  } else {
    @lab.link(args, "wan", "11:01", unix + "wan")
    let endpoint = match peer {
      None => unix + "lan"
      Some(port) =>
        "server=off,addr.type=inet,addr.host=127.0.0.1,addr.port=\{port}"
    }
    @lab.link(args, "lan", "12:01", endpoint)
  }
  if !missing {
    @lab.state_disk(args, dir)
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
#callsite(autofill(loc))
async fn isolated(
  loc~ : SourceLoc,
  run : async (@async.TaskGroup, String) -> Unit,
) -> Unit {
  let finish = @lab.timer("wired", loc~)
  defer finish()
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
