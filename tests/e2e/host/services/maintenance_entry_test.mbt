///|
async fn direct(profile : String) -> Unit {
  let text = entry("/bin/uptime", [], 0, profile~)
  guard text.trim().split(" ").to_array() is ["Uptime:", seconds, "s"] else {
    fail(profile + ": invalid uptime")
  }
  assert_true(@string.parse_int64(seconds) >= 0L)
  for
    (name, arg) in [
      ("/bin/uptime", "--bad"),
      ("/bin/cat", "/etc/shadow"),
      ("/bin/ip", "write"),
      ("/sbin/service", "start"),
      ("/bin/lsh", "--bad"),
      ("-lsh", "--bad"),
    ] {
    ignore(entry(name, [arg], 2, profile~))
  }
  if profile == "providers_development" {
    ignore(entry("/sbin/lepus", ["shell"], 64, profile~))
  }
}

///|
async fn reject_markers(profile : String) -> Unit {
  for marker in retired {
    for value in ["", "partial"] {
      for
        (name, args) in [
          ("/bin/uptime", []),
          ("/bin/lsh", ["--bad"]),
          ("-lsh", ["--bad"]),
          ("lepus", ["shell"]),
        ] {
        let out = entry(name, args, 64, profile~, vars=[marker + "=" + value])
        assert_false(
          out.contains("Uptime:"),
          msg=profile + " " + marker + " " + name,
        )
      }
    }
  }
}

///|
async test "diagnostic profiles dispatch commands and preserve invalid arguments" {
  for profile in ["providers", "providers_development"] {
    direct(profile)
  }
}

///|
async test "diagnostic profiles reject retired WAN markers before diagnostics or login" {
  for profile in ["providers", "providers_development"] {
    reject_markers(profile)
  }
}
