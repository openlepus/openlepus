///|
// Record fixed markers only. The serial stream also carries device identity
// and setup credentials. Keep observing after a reset on the same console.
let boot_markers : ReadOnlyArray[String] = [
  "UEFI firmware", "BdsDxe: loading", "BdsDxe: starting", "BdsDxe: failed", "BdsDxe:",
  "Start PXE over", "Start HTTP Boot over", "UEFI Interactive Shell", "Synchronous Exception",
  "ASSERT [", "OpenLepus EFI: selecting boot slot", "selected slot A", "selected slot B",
  "selected slot R", "checking slot A", "checking slot B", "kernel read", "kernel verified",
  "archive verified", "start slot A", "start slot B", "Linux EFI stub", "OpenLepus EFI: failure",
  "OpenLepus EFI: failed slot", "OpenLepus EFI: Web Rescue", "EFI stub: Booting Linux",
  "Linux version", "Waiting for root device", "VFS: Cannot open root device", "VFS: Mounted root",
  "SQUASHFS error", "Kernel panic", "Run /init", "init: fatal", "init: ready pid=1",
  "init: spawn failed", "startup owner", "startup settings", "startup ports", "routing ready",
  "init: reboot", "reboot: Restarting system", "BROM: SD boot", "watchdog timeout",
  "Web Rescue", "lwIP listening", "lease discovery", "lease=", "relay ready", "wr bound",
  "wr resolved", "wr failed", "settings committed", "settings restored", "factory reset complete",
  "browser started", "control request", "control completed", "control failed", "browser finished",
]

///|
priv struct BootTrace {
  start : Int64
  mut lines : Int32
  mut last_ms : Int64
  events : Array[String]
}

///|
fn BootTrace::observe(self : BootTrace, line : String, now : Int64) -> Unit {
  self.lines += 1
  self.last_ms = now - self.start
  for marker in boot_markers {
    if line.contains(marker) {
      if self.events.length() == 24 {
        ignore(self.events.remove(0))
      }
      self.events.push("\{self.last_ms}ms \{marker}")
      break
    }
  }
}

///|
// Task groups overlap when two tests run concurrently. Match by identity,
// never by whichever case most recently launched a guest.
priv struct CaseTrace {
  mut max_lag_ms : Int64
  network : Array[NetworkTrace]
  start : Int64
  streams : Array[(String, BootTrace)]
}

///|
let active_traces : Array[(@async.TaskGroup, CaseTrace)] = []

///|
#callsite(autofill(loc))
pub fn observer(
  group : @async.TaskGroup,
  role~ : String = "guest",
  loc~ : SourceLoc,
) -> (String) -> Unit {
  for (owner, trace) in active_traces {
    if physical_equal(owner, group) {
      let stream : BootTrace = {
        start: trace.start,
        lines: 0,
        last_ms: 0,
        events: [],
      }
      if trace.streams.length() == 16 {
        ignore(trace.streams.remove(0))
      }
      let label = match role {
        "router" | "client" | "upstream" | "browser" | "board" => role
        _ => "guest"
      }
      trace.streams.push((label + " " + loc.to_string(), stream))
      return line => stream.observe(line, @async.now())
    }
  }
  _ => ()
}

///|
// Linux PSI reports the percentage of time with at least one stalled task.
// Missing pressure counters must not turn an E2E failure into a logging error.
async fn pressure(resource : String) -> Json {
  try {
    let data = @fs.read_text("/proc/pressure/" + resource)
    guard data.strip_prefix("some avg10=") is Some(rest) &&
      rest.split_once(" ") is Some((value, _)) else {
      return Json::null()
    }
    Json::number(@string.parse_double(value))
  } catch {
    _ => Json::null()
  }
}

///|
async fn CaseTrace::save(self : CaseTrace, loc : SourceLoc) -> Unit {
  let elapsed = @async.now() - self.start
  for net in self.network {
    println("e2e network " + @json.to_json(net).stringify())
  }
  let streams = self.streams.map(pair => {
    let (source, t) = pair
    let stages = t.events.join(" -> ")
    println(
      "e2e failure \{loc} stream=\{source} elapsed=\{elapsed}ms lines=\{t.lines} last=\{t.last_ms}ms stages=[\{stages}]",
    )
    (
      {
        "source": source,
        "lines": t.lines,
        "last_ms": t.last_ms.to_double(),
        "events": t.events,
      } : Json)
  })
  guard @env.get_env_var("OPENLEPUS_E2E_EVIDENCE") is Some(dir) &&
    dir.has_prefix("/") &&
    @env.rand(8) is Some(id) else {
    return
  }
  let report : Json = {
    "case": loc.to_string(),
    "elapsed_ms": elapsed.to_double(),
    "host_timer_lag_max_ms": self.max_lag_ms.to_double(),
    "streams": streams,
    "network": self.network,
    "host_psi_some_avg10_pct": {
      "cpu": pressure("cpu"),
      "memory": pressure("memory"),
      "io": pressure("io"),
    },
  }
  @fs.mkdir(dir, recursive=true, allow_existing=true, permission=0o700)
  let name = "failure-" + @hex.encode(id) + ".json"
  @fs.write_text(
    dir + "/" + name,
    report.stringify() + "\n",
    permission=0o600,
    create_mode=CreateNew,
  )
  println("e2e evidence \{name} \{loc}")
}

///|
#callsite(autofill(loc))
pub async fn observed(
  loc~ : SourceLoc,
  run : async (@async.TaskGroup) -> Unit,
) -> Unit {
  let trace : CaseTrace = {
    max_lag_ms: 0L,
    start: @async.now(),
    streams: [],
    network: [],
  }
  defer (if @env.get_env_var("GITHUB_ACTIONS") == Some("true") ||
    @env.get_env_var("OPENLEPUS_TEST_LOG") == Some("debug") {
    println("e2e host_timer_lag_max_ms=\{trace.max_lag_ms} \{loc}")
    for net in trace.network {
      println(
        "e2e capture vm=\{net.guest} \{net.link} \{net.status} frames=\{net.frames} events=\{net.events.length()}",
      )
    }
  })
  errdefer @async.protect_from_cancel(() => {
    trace.save(loc) catch {
      _ => println("e2e evidence unavailable")
    }
  })
  @async.with_task_group(group => {
    active_traces.push((group, trace))
    // Diagnostic only. Never subtract host lag from a protocol deadline.
    group.spawn_bg(no_wait=true, () => {
      while true {
        let expected = @async.now() + 1000L
        @async.sleep(1000)
        let lag = @async.now() - expected
        if lag > trace.max_lag_ms {
          trace.max_lag_ms = lag
        }
      }
    })
    defer active_traces.retain(pair => !physical_equal(pair.0, group))
    run(group)
  })
}
