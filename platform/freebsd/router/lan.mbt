///|
fn lan_read() -> Int32 {
  @channel.lan_read()
}

///|
#borrow(dst)
extern "C" fn random_bytes(dst : FixedArray[UInt64], size : UInt64) -> Unit = "arc4random_buf"

///|
fn nonce() -> UInt64 {
  let word : FixedArray[UInt64] = [0UL]
  random_bytes(word, 8UL)
  word[0]
}

///|
extern "C" fn activate(subnet : Int32) -> Int32 = "lan_activate"

///|
fn report_switch(n : Int32, result : Int32, actual : Int32) -> Unit {
  eprintln("switch \{n} rc=\{result} actual=\{actual}")
}

///|
fn lan_set(n : Int32) -> Int32 {
  guard n is (1..<=3) else { return -1 }
  let result = activate(41 + n)
  report_switch(n, result, lan_read())
  if result == 0 && lan_read() == n {
    0
  } else {
    1
  }
}

///|
fn commit(n : Int32) -> Int32 {
  guard n is (1..<=3) else { return -1 }
  store_byte(n)
}

///|
extern "C" fn store_byte(n : Int32) -> Int32 = "lan_commit"

///|
#borrow(bytes)
extern "C" fn read_saved(bytes : FixedArray[Byte]) -> Int32 = "lan_saved"

///|
fn saved() -> Int32 {
  let bytes : FixedArray[Byte] = [0, 0]
  match read_saved(bytes) {
    -2 => 1
    1 if bytes[0] is (1..<=3) => bytes[0].to_int()
    _ => -1
  }
}

///|
// Only the controller owns a trial. The delay lets the HTTPS reply leave before the address changes.
let trial : Ref[@service.Trial[Int32]] = Ref(Confirmed(1))

///|
let queued : Ref[Int32?] = Ref(None)

///|
fn ip(n : Int32) -> String {
  @channel.lan_ip(n)
}

///|
fn now() -> Int32 {
  uptime_seconds().to_int()
}

///|
fn expire() -> Unit {
  if trial.val.decide(now(), confirmed=false) is Restore(last) {
    let applied = lan_set(last) == 0
    trial.val = trial.val.complete(if applied { Restored } else { Incomplete })
    if applied {
      checkpoint(4)
    }
  }
}

///|
async fn reading() -> @metrics.NetworkReading? {
  let n = lan_read()
  guard n > 0 else { return None }
  let settings = plan(n)
  let current = trial_status()
  guard current is Some(info) else { return None }
  Some({
    sample: None,
    state: {
      controller: Some(Current),
      storage: None,
      wired_request: None,
      wireless_request: None,
      health: None,
      wireless_subnet: None,
      wireless: None,
      tf_operations: None,
      tf_build: None,
      boot_session: None,
      release: None,
      slot: None,
      trial: false,
      wan: { address: "198.51.100.1/24", rx: "0", tx: "0", },
      uplink: None,
      lan: { address: ip(n) + "/24", rx: "0", tx: "0", },
      traffic: None,
      online: false,
      evidence: None,
      leases: [],
      dhcp: None,
      dns: None,
      settings,
      setup_lan: None,
      deadline: info.deadline,
      trial_id: if info.deadline > 0 {
        Some(info.trial_id)
      } else {
        None
      },
    },
  })
}

///|
async fn submit(
  call : @protocol.Call,
  lang : @ui.Locale,
  body : &@io.BinaryReader,
) -> ResultBody {
  guard call.origin == "https://" + call.host &&
    call.mime == "application/json" &&
    call.address == ip(lan_read()) &&
    call.host == call.address &&
    @routes.dashboard(Post, call.target) is Submit &&
    @model.AdminAction::parse(call.target) is Some(Configure(Wired, op)) else {
    return message(lang, 403, LocalOnly)
  }
  guard read_body(body, limit=4096) is Some(data) else {
    return message(lang, 413, SettingsLarge)
  }
  let raw = @utf8.decode(data)
  expire()
  match op {
    Apply => {
      guard trial.val is Confirmed(last) && queued.val is None else {
        return message(lang, 409, TrialPending)
      }
      let s = @model.Settings::decode(raw) catch {
        _ => return message(lang, 400, SettingsFormat)
      }
      guard s.problem() is None else {
        return message(lang, 422, SettingsFormat)
      }
      let n = if s.lan == ip(2) {
        2
      } else if s.lan == ip(3) {
        3
      } else if s.lan == ip(1) {
        1
      } else {
        0
      }
      guard n > 0 && s == plan(n) && n != last else {
        return message(lang, 422, SettingsFormat)
      }
      guard lan_read() == last else {
        return message(lang, 500, SettingsFailed)
      }
      queued.val = Some(n)
      message(lang, 202, WiredApplying)
    }
    Confirm => {
      let ack = @model.Confirmation::decode(raw) catch {
        _ => return message(lang, 409, TrialExpired)
      }
      let (_, deadline) = trial.val.status()
      guard trial.val.decide(
          now(),
          confirmed=ack.matches(trial.val.id(), deadline),
        )
        is Persist(n) else {
        return message(lang, 409, TrialExpired)
      }
      let saved = lan_read() == n && commit(n) == 0
      trial.val = trial.val.complete(if saved { Saved } else { Incomplete })
      guard saved else { return message(lang, 500, SettingsFailed) }
      message(lang, 202, UpdateConfirmed)
    }
  }
}

///|
fn plan(n : Int32) -> @model.Settings {
  let s = @model.Settings::initial()
  {
    ..s,
    wan: "198.51.100.1",
    gateway: "198.51.100.2",
    resolver: "198.51.100.2",
    lan: ip(n),
    first: ip(n) + "00",
    last: ip(n) + "50",
  }
}
