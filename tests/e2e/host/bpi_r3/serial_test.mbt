///|
/// Only static milestone names and counters leave the interactive console.
/// The boot ROM uses stderr. Linux and shell prompts use stdout.
struct Capture {
  note : (String) -> Unit
  mut uart : String
  mut resets : Int32
  mut boots : Int32
  mut allowed : Int32
  mut serial_history : String
  mut error_history : String
  folder : String?
  mut emulator : String
  mut partial : String
  mut received : Int32
  mut diagnostics : Int32
  mut dropped : Int32
  mut failure : String?
  mut manager : String
  mut identity : String
  mut expected : String
  supervised : Map[String, Bool]
  changed : @aqueue.Queue[Bool]
  mut closed : Int32
  started : Int64
}

///|
fn capture(note~ : (String) -> Unit = _ => ()) -> Capture {
  {
    note,
    uart: "",
    resets: 0,
    boots: 0,
    allowed: 0,
    serial_history: "",
    error_history: "",
    folder: @env.get_env_var("OPENLEPUS_BPI_R3_LOG_DIR"),
    emulator: "",
    partial: "",
    received: 0,
    diagnostics: 0,
    dropped: 0,
    failure: None,
    manager: "",
    identity: "",
    expected: "",
    supervised: {},
    changed: @aqueue.Queue(kind=DiscardOldest(1)),
    closed: 0,
    started: @async.now(),
  }
}

///|
fn pid(line : String, prefix : String) -> String? {
  guard line.find(prefix) is Some(i) else { return None }
  let rest = line[i + prefix.length():]
  let mut n = 0
  while n < rest.length() && rest[n] is ('0'..<='9') {
    n += 1
  }
  if n == 0 {
    None
  } else {
    Some(rest[:n].to_owned())
  }
}

///|
fn Capture::observe(self : Capture, line : String) -> Unit {
  (self.note)(line)
  if line.has_prefix("Wired device ") {
    self.identity = line
  }
  for action in ["owner", "started", "reaped"] {
    if pid(line, "init: " + action + " pid=") is Some(id) {
      if action == "reaped" {
        if self.supervised.contains(id) {
          self.supervised.remove(id)
          if self.expected == id {
            self.expected = ""
          } else {
            self.failure = Some("unexpected supervised exit pid=" + id)
          }
        }
      } else {
        self.supervised[id] = true
        if action == "started" {
          self.manager = id
        }
      }
    }
  }
}

///|
async fn Capture::feed(
  self : Capture,
  chunk : String,
  err~ : Bool = false,
) -> Unit {
  let previous = if err { self.emulator } else { self.uart }
  let data = previous + chunk
  let recent = data[maximum(0, previous.length() - 80):]
  if self.folder is Some(_) {
    let history = (if err { self.error_history } else { self.serial_history }) +
      chunk
    let tail = history[maximum(0, history.length() - 131072):].to_owned()
    if err {
      self.error_history = tail
    } else {
      self.serial_history = tail
    }
  }
  if err {
    for marker in ["mtk-toprgu: watchdog timeout", "BROM: SD boot"] {
      let begin = maximum(0, previous.length() - marker.length() + 1)
      for _ in 1..<data[begin:].split(marker).count() {
        (self.note)(marker)
        if marker == "BROM: SD boot" {
          self.boots += 1
          self.supervised.clear()
          if self.boots > self.allowed + 1 {
            self.failure = Some("unexpected SD boot")
          }
        } else {
          self.resets += 1
          if self.resets > self.allowed {
            self.failure = Some("unexpected watchdog reset")
          }
        }
      }
    }
  }
  for
    fatal in [
      "Kernel panic", "init: fatal", "Failed to execute /init", "Unknown command",
      "Wrong Ramdisk", "BROM: missing", "BROM: invalid", "Wrong Image Format", "has no peer",
      "OpenLepus Rescue: fatal error",
    ] {
    if recent.contains(fatal) {
      self.failure = Some(fatal)
    }
  }
  let excess = maximum(0, data.length() - 131072)
  self.dropped += excess
  if err {
    self.diagnostics += chunk.length()
    self.emulator = data[excess:].to_owned()
  } else {
    self.received += chunk.length()
    self.uart = data[excess:].to_owned()
    let lines = (self.partial + chunk).split("\n").to_array()
    for line in lines[:lines.length() - 1] {
      self.observe(line.to_owned())
    }
    let tail = lines[lines.length() - 1]
    self.partial = tail[maximum(0, tail.length() - 512):].to_owned()
  }
  self.changed.put(true)
}

///|
fn Capture::report(
  self : Capture,
  stage : String,
  err~ : Bool = false,
  markers : Array[String],
) -> String {
  let text = if err { self.emulator } else { self.uart }
  let source = if err { "stderr" } else { "uart" }
  let seen = markers.filter(s => text.contains(s)).join(",")
  let missing = markers.filter(s => !text.contains(s)).join(",")
  let elapsed = @async.now() - self.started
  "BPI-R3 " +
  stage +
  " after \{elapsed} ms: source=\{source} seen=\{seen} missing=\{missing} uart=\{self.received} stderr=\{self.diagnostics} dropped=\{self.dropped} boots=\{self.boots} resets=\{self.resets} closed=\{self.closed}/2"
}

///|
struct Board {
  extra_lan : Array[String]
  machine : @lab.Machine
  log : Capture
  port : String
  dir : String
  group : @async.TaskGroup
  wan : String
}

///|
fn Board::healthy(
  self : Board,
  markers~ : Array[String] = [],
  err~ : Bool = false,
) -> Unit raise {
  if self.log.failure is Some(reason) {
    fail(self.log.report(reason, markers, err~))
  }
  if self.machine.child.try_wait() is Some(code) {
    fail(
      self.log.report(
        "guest exited with status " + code.to_string(),
        markers,
        err~,
      ),
    )
  }
  if self.log.closed == 2 {
    fail(self.log.report("guest exited", markers, err~))
  }
}

///|
async fn Board::expect(
  self : Board,
  markers : Array[String],
  timeout~ : Int32 = 90000,
  err~ : Bool = false,
) -> String {
  let c = self.log
  guard @async.with_timeout_opt(timeout, () => {
      for ;; {
        self.healthy(markers~, err~)
        let text = if err { c.emulator } else { c.uart }
        let mut end = 0
        for marker in markers {
          guard text.find(marker) is Some(i) else {
            end = 0
            break
          }
          end = maximum(end, i + marker.length())
        }
        if end > 0 {
          if err {
            c.emulator = text[end:].to_owned()
          } else {
            c.uart = text[end:].to_owned()
          }
          break text[:end].to_owned()
        }
        ignore(c.changed.get())
      }
    })
    is Some(found) else {
    fail(c.report("timeout", markers, err~))
  }
  found
}

///|
async fn Board::send(self : Board, line : String) -> Unit {
  self.machine.child.stdin.write(@utf8.encode(line + "\r"))
}

///|
let linux : Array[String] = [
  "Starting kernel", "Machine model: Bananapi BPI-R3", "GICv3: 256 SPIs", "Brought up 1 node, 4 CPUs",
  "Linux  /  ARM64", "init: ready pid=1",
]

///|
async test "fragmented UART remains separate from emulator diagnostics" {
  let c = capture()
  c.feed("Starting kernel\nMachine mo")
  c.feed("BROM: SD boot", err=true)
  c.feed("del: Bananapi BPI-R3\ninit: star")
  c.feed("ted pid=123\n")
  assert_true(c.uart.contains(linux[1]))
  assert_false(c.uart.contains("BROM"))
  assert_eq(c.manager, "123")
  c.feed("init: reaped pid=123 status=1\n")
  assert_true(c.failure is Some(_))
}

///|
async test "missing model evidence excludes interactive output" {
  let c = capture()
  c.feed("private-input\n" + linux.filter(s => s != linux[1]).join("\n"))
  let report = c.report("timeout", linux)
  assert_true(
    report.contains("missing=" + linux[1] + " uart=") &&
    report.contains("seen=" + linux[0]) &&
    report.contains("init: ready pid=1"),
  )
  assert_false(report.contains("private-input"))
}

///|
fn maximum(a : Int32, b : Int32) -> Int32 {
  if a > b {
    a
  } else {
    b
  }
}

///|
async test "failure remains latched across consumption and bounded history" {
  let c = capture()
  c.feed("Kernel pa")
  c.feed("nic")
  c.feed("x".repeat(131073))
  assert_eq(c.failure, Some("Kernel panic"))
  assert_true(c.dropped > 0 && c.uart.length() == 131072)
  c.feed("BROM: SD boot", err=true)
  assert_true(
    c
    .report("diagnostic", ["BROM: SD boot"], err=true)
    .contains("seen=BROM: SD boot"),
  )
}

///|
async test "only the explicitly expected manager can exit" {
  let c = capture()
  c.feed("init: started pid=71\ninit: owner pid=82\n")
  c.expected = c.manager
  c.feed("init: reaped pid=71 status=9\ninit: started pid=73\n")
  assert_true(c.failure is None && c.expected == "" && c.manager == "73")
  c.feed("init: reaped pid=82 status=1\n")
  assert_true(c.failure is Some(_))
}

///|
async fn Capture::save(self : Capture) -> Unit {
  guard self.folder is Some(dir) else { return }
  guard dir.has_prefix("/") && @env.rand(8) is Some(id) else {
    fail("private serial log directory must be absolute")
  }
  for
    (prefix, text) in [
      ("serial", self.serial_history),
      ("emulator", self.error_history),
    ] {
    @fs.write_text(
      dir + "/" + prefix + "-" + @hex.encode(id) + ".log",
      text,
      permission=0o600,
      create_mode=CreateNew,
    )
  }
}

///|
async test "split reset markers count once and unsolicited boots stay latched" {
  let c = capture()
  c.feed("BROM: SD boot\n", err=true)
  c.allowed = 1
  c.feed("mtk-toprgu: watchdog time", err=true)
  c.feed("out, resetting system\nBROM: SD", err=true)
  c.feed(" boot\n", err=true)
  assert_eq(c.boots, 2)
  assert_eq(c.resets, 1)
  assert_true(c.failure is None)
  c.feed("BROM: SD boot\nBROM: SD boot\n", err=true)
  assert_eq(c.boots, 4)
  assert_eq(c.failure, Some("unexpected SD boot"))
}
