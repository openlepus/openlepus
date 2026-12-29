///|
fn lease_duration(seconds : Double) -> String {
  if !(seconds > 0.0) {
    return "—"
  }
  if seconds == 4294967295.0 {
    return t("Unlimited", "无限期")
  }
  if seconds < 60.0 {
    return seconds.to_int().to_string() + t(" s", " 秒")
  }
  let mins = (seconds / 60.0).to_int()
  let hours = (mins / 60).to_string() + t(" h", " 小时")
  let rest = (mins % 60).to_string() + t(" min", " 分钟")
  if mins < 60 {
    rest
  } else if mins % 60 == 0 {
    hours
  } else {
    hours + " " + rest
  }
}

///|
fn display_station(h : Snapshot) -> Unit {
  @browser.set_text("ssid", station_ssid(h))
  let channel = h.number("channel")
  @browser.set_text(
    "signal",
    if channel > 0.0 {
      h.number("rssi").to_int().to_string() + " dBm"
    } else {
      "—"
    },
  )
  @browser.set_text(
    "channel",
    if channel > 0.0 {
      channel.to_int().to_string()
    } else {
      "—"
    },
  )
  let auth = station_value(h, "auth")
  @browser.set_text(
    "auth",
    if auth == "Open" {
      t("Open", "开放")
    } else {
      auth
    },
  )
  @browser.set_text("resolver", station_value(h, "resolver"))
}

///|
fn display_client(h : Snapshot, up : Bool) -> Unit {
  @browser.set_text(
    "server",
    if up {
      station_value(h, "server")
    } else {
      "—"
    },
  )
  let lease = if up { h.number("lease_s") } else { 0.0 }
  @browser.set_text("lease-time", lease_duration(lease))
  @browser.set_text(
    "lease-left",
    lease_duration(
      if !up || lease == 4294967295.0 {
        lease
      } else {
        h.number("left_s")
      },
    ),
  )
  let state = h.number("dhcp_state")
  @browser.set_text(
    "client",
    if !up {
      t("Waiting", "等待租约")
    } else if state == 1.0 {
      t("Bound", "已获取地址")
    } else if state == 2.0 {
      t("Renewing", "续租中")
    } else if state == 3.0 {
      t("Rebinding", "重新绑定中")
    } else {
      "—"
    },
  )
}

///|
fn hex_bytes(raw : String, limit : Int32) -> Bytes? {
  let n = raw.length()
  guard n > 0 && n <= limit * 2 && n % 2 == 0 else { return None }
  let out : FixedArray[Byte] = FixedArray::make(n / 2, 0)
  for i in 0..<n {
    let c = raw[i].to_int()
    let digit = match c {
      48..<=57 => c - 48
      97..<=102 => c - 87
      _ => return None
    }
    out[i / 2] = ((out[i / 2].to_int() << 4) + digit).to_byte()
  }
  Some(Bytes::from_array(out))
}

///|
fn station_ssid(h : Snapshot) -> String {
  let raw = h.label("ssid_hex")
  guard hex_bytes(raw, 32) is Some(data) else { return "—" }
  @utf8.decode(data) catch {
    _ => "0x" + raw
  }
}

///|
fn station_value(h : Snapshot, key : String) -> String {
  match h.label(key) {
    "" | "0.0.0.0" => "—"
    s => s
  }
}
