///|
pub struct Console {
  machine : Machine
  lines : @aqueue.Queue[String]
}

///|
pub async fn free_port() -> String {
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
  listener.local_addr().port.to_string()
}

///|
pub async fn Console::send(self : Console, command : String) -> Unit {
  guard !command.contains("\n") else { fail("invalid console command") }
  self.machine.child.stdin.write(@utf8.encode(command + "\n"))
}

///|
/// Anchors match literal serial lines, prefixes or suffixes. Never interpret
/// the guest output or the caller's text as a regular expression.
pub async fn Console::until(
  self : Console,
  pattern : String,
  timeout~ : Int32 = 50000,
) -> String {
  let prefix = pattern.has_prefix("^")
  let suffix = pattern.has_suffix("$")
  let start = if prefix { 1 } else { 0 }
  let end = pattern.length() - (if suffix { 1 } else { 0 })
  guard end > start else { fail("empty serial pattern") }
  let text = pattern[start:end].to_owned()
  guard @async.with_timeout_opt(timeout, () => {
      for ;; {
        let line = self.lines.get() catch {
          @aqueue.QueueAlreadyClosed => {
            let status = match self.machine.child.try_wait() {
              Some(code) => code.to_string()
              None => "pending"
            }
            fail("guest serial EOF before " + pattern + " (exit=\{status})")
          }
          err => raise err
        }
        let matched = if prefix && suffix {
          line == text
        } else if prefix {
          line.has_prefix(text)
        } else if suffix {
          line.has_suffix(text)
        } else {
          line.contains(text)
        }
        if matched {
          break line
        }
      }
    })
    is Some(line) else {
    fail("missing serial output: " + pattern)
  }
  line
}

///|
pub async fn Console::milestones(self : Console, names : Array[String]) -> Unit {
  @async.with_timeout(50000, () => {
    let pending : Map[String, Bool] = Map([])
    for name in names {
      pending[name] = true
    }
    while !pending.is_empty() {
      let line = self.lines.get()
      pending.remove(
        if line.has_prefix("init: started pid=") {
          "init: started"
        } else {
          line
        },
      )
    }
  })
}

///|
pub async fn Console::lease(client : Console, last~ : Int32 = 150) -> String {
  guard last is (100..<=254) else { fail("invalid client pool endpoint") }
  let lease = client.until("^lease=10.42.0.")
  guard lease.strip_prefix("lease=10.42.0.") is Some(rest) &&
    rest.strip_suffix(" mask=255.255.255.0 gateway=10.42.0.1 dns=10.42.0.1")
    is Some(ip) else {
    fail("bad lease")
  }
  let host = @string.parse_int(ip)
  assert_true(host >= 100 && host <= last)
  lease
}

///|
#callsite(autofill(loc))
pub async fn console(
  role~ : String = "guest",
  loc~ : SourceLoc,
  group : @async.TaskGroup,
  args : Array[String],
  on_line~ : (String) -> Unit = _ => (),
  on_chunk? : (String) -> Unit,
) -> Console {
  let observe_line = observer(group, role~, loc~)
  let machine = launch(
    group,
    "qemu-system-aarch64",
    capture_network(group, args),
  )
  let lines : @aqueue.Queue[String] = @aqueue.Queue(kind=DiscardOldest(4096))
  group.spawn_bg(no_wait=true, () => {
    defer lines.close()
    if on_chunk is Some(observe) {
      let mut pending = ""
      while machine.child.stdout.read() is Some(bytes) {
        let raw = @utf8.decode_lossy(bytes)
        observe(raw)
        let parts = (pending + raw).split("\n").to_array()
        pending = parts.last().unwrap().to_owned()
        guard pending.length() <= 65536 else { fail("serial line too long") }
        for i in 0..<(parts.length() - 1) {
          let line = parts[i].trim_end().to_owned()
          observe_line(line)
          on_line(line)
          lines.put(line)
        }
      }
      return
    }
    while machine.child.stdout.text.read_line() is Some(raw) {
      let line = raw.trim_end().to_owned()
      observe_line(line)
      on_line(line)
      lines.put(line)
    }
  })
  { machine, lines, }
}

///|
/// Have QEMU bind the loopback port itself. A free port sampled before
/// firmware startup may belong to another guest by the time the client boots.
#callsite(autofill(loc))
pub async fn forwarded_console(
  group : @async.TaskGroup,
  args : Array[String],
  backend~ : String,
  guest~ : Int32,
  role~ : String = "guest",
  loc~ : SourceLoc,
  on_line~ : (String) -> Unit = _ => (),
  on_chunk? : (String) -> Unit,
) -> (Console, String) {
  args.append([
    "-netdev",
    "user,id=" +
    backend +
    ",restrict=on,hostfwd=tcp:127.0.0.1:0-10.0.2.15:" +
    guest.to_string(),
    "-device",
    "virtio-net-device,netdev=" + backend + ",mac=52:54:00:00:03:01",
  ])
  console_with_forward(
    group,
    args,
    backend~,
    guest~,
    role~,
    loc~,
    on_line~,
    on_chunk?,
  )
}

///|
/// Resolve a loopback forward on a user network supplied by the caller.
#callsite(autofill(loc))
pub async fn console_with_forward(
  group : @async.TaskGroup,
  args : Array[String],
  backend~ : String,
  guest~ : Int32,
  role~ : String = "guest",
  loc~ : SourceLoc,
  on_line~ : (String) -> Unit = _ => (),
  on_chunk? : (String) -> Unit,
) -> (Console, String) {
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
  args.append([
    "-qmp",
    "tcp:127.0.0.1:" + listener.local_addr().port.to_string(),
  ])
  let vm = console(group, args, role~, loc~, on_line~, on_chunk?)
  errdefer @async.protect_from_cancel(() => vm.machine.stop())
  let monitor = MediaMonitor::accept(listener)
  defer monitor.close()
  (vm, monitor.forwarded_port(guest, backend~))
}
