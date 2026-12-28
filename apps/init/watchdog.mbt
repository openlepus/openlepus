///|
const WATCHDOG_SECONDS = 30

///|
const FEED_MS = 5000

///|
const STALE_MS = 10000L

///|
// Opening arms the device. Keep setup and disarm on failure in one native call.
#borrow(model, owner)
extern "C" fn watchdog_open(
  model : Bytes,
  seconds : Int32,
  owner : FixedArray[Int32],
) -> Int32 = "openlepus_watchdog_open"

///|
extern "C" fn watchdog_ping(fd : Int32) -> Int32 = "openlepus_watchdog_ping"

///|
#derive(Eq)
priv enum FeedState {
  Feeding
  Stalled
  Failed(Int32)
}

///|
priv struct Watchdog {
  feed : () -> Int32
  interval : Int32
  mut due : Int64
  mut state : FeedState
}

///|
fn r3_compatible(compatible : String) -> Bool {
  compatible.has_prefix("bananapi,bpi-r3\u0000")
}

///|
/// Only the direct BPI-R3 device image owns this timer. Keep the descriptor
/// through the final sync. Linux stops the MTK watchdog on orderly reboot.
fn board_watchdog() -> Watchdog? {
  guard r3_compatible(
    proc_text(b"/sys/firmware/devicetree/base/compatible\x00"),
  ) else {
    return None
  }
  let owner : FixedArray[Int32] = [-1]
  let err = watchdog_open(b"mtk-wdt\x00", WATCHDOG_SECONDS, owner)
  let fd = owner[0]
  guard fd >= 0 else {
    println("init: watchdog unavailable errno=\{err}")
    return None
  }
  let interval = if err == 0 {
    println(
      "init: watchdog mtk-wdt single-stage timeout=\{WATCHDOG_SECONDS}s interval=\{FEED_MS / 1000}s",
    )
    FEED_MS
  } else {
    // Opening can arm the timer before configuration fails. If the driver
    // refuses to stop it, retain ownership and use a short retry interval.
    println("init: watchdog could not disarm after setup failure errno=\{err}")
    1000
  }
  Some({
    feed: () => watchdog_ping(fd),
    interval,
    due: monotonic_ms() + interval.to_int64(),
    state: Feeding,
  })
}

///|
/// Called only after supervision. A child exit or a shorter retry deadline
/// can wake us early but must never postpone the next scheduled keepalive.
fn Watchdog::wait(
  self : Watchdog,
  delay : Int32,
  now : Int64,
  progress : Int64,
) -> Int32 {
  if now >= self.due {
    let state = if progress > now || progress < 0L || now - progress >= STALE_MS {
      Stalled
    } else {
      match (self.feed)() {
        0 => Feeding
        err => Failed(err)
      }
    }
    if state != self.state {
      match state {
        Stalled => println("init: watchdog supervision stalled")
        Failed(err) => println("init: watchdog keepalive failed errno=\{err}")
        Feeding => println("init: watchdog feeding resumed")
      }
      self.state = state
    }
    self.due = now + self.interval.to_int64()
  }
  let remaining = (self.due - now).to_int()
  if delay < 0 {
    remaining
  } else {
    delay.min(remaining)
  }
}
