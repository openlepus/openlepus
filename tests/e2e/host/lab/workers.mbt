///|
pub async fn Console::command(
  self : Console,
  name : String,
  radio~ : Bool = true,
) -> String {
  let cmd = if name == "sample" { "dhcp-status" } else { name }
  self.send(cmd)
  ignore(self.until("^init: " + cmd + "$"))
  match name {
    "owner-status" => {
      assert_eq(
        self.until("^owner: lan-dns="),
        if radio {
          "owner: lan-dns=1 radio-dns=1 proxy=1 ap=1 station=1"
        } else {
          "owner: lan-dns=1 radio-dns=0 proxy=1 ap=0 station=0"
        },
      )
      ignore(
        self.until(
          if radio {
            "^owner: lan-dhcp=1 radio-dhcp=1$"
          } else {
            "^owner: lan-dhcp=1 radio-dhcp=0$"
          },
        ),
      )
      ""
    }
    "dns-status" | "dhcp-status" | "sample" => {
      let dns = name == "dns-status"
      let fields = if dns {
        ["lan-dns", "radio-dns", "proxy", "ap", "station"]
      } else {
        ["lan-dhcp", "radio-dhcp"]
      }
      let line = self.until("^owner: pids " + fields[0] + "=")
      let parts = line.split(" ").to_array()
      assert_eq(parts.length(), fields.length() + 2)
      let pids = []
      for i, key in fields {
        guard parts[i + 2].strip_prefix(key + "=") is Some(pid) else {
          fail("missing worker pid")
        }
        assert_true(@string.parse_int(pid) >= 0)
        pids.push(pid.to_owned())
      }
      if !dns {
        let sample = self.until("^owner: lan-pss-kib ")
        guard sample.split(" ").to_array() is [_, _, a, b, c] &&
          a.strip_prefix("dns=") is Some(d) &&
          b.strip_prefix("dhcp=") is Some(h) &&
          c.strip_prefix("at=") is Some(at) else {
          fail("missing PSS")
        }
        ignore(@string.parse_int(at))
        if d != "unknown" {
          assert_true(@string.parse_int(d) > 0)
        }
        if h != "unknown" && h != "shared" {
          assert_true(@string.parse_int(h) > 0)
        }
        if name == "sample" {
          assert_true(
            d != "unknown" &&
            h != "unknown" &&
            (h == "shared") == (profile() == "combined"),
          )
          println(sample)
        }
      }
      pids.join(" ")
    }
    "wan-drop-default" | "wan-resolver-generation" =>
      self.until("^owner: resolver generation=")
    "wan-status" => {
      let rows = []
      for ;; {
        let line = self.until("^owner: wan ")
        let value = line.strip_prefix("owner: wan ").unwrap()
        if value.has_prefix("clients=") {
          assert_eq(value.to_owned(), "clients=0")
          break
        }
        if value.has_prefix("server=") {
          guard value.split("@").to_array() is [server, "eth0" | "eth1"] else {
            fail("missing resolver interface")
          }
          rows.push(server.to_owned())
        } else {
          let parts = value.split(" ").to_array()
          let n = if value.has_prefix("inet ") { 2 } else { 3 }
          guard parts.length() >= n else { fail("short WAN row") }
          rows.push(parts[:n].map(x => x.to_owned()).join(" "))
        }
      }
      rows.join("\n")
    }
    _ => {
      ignore(self.until("^owner: " + name + "$"))
      ""
    }
  }
}
