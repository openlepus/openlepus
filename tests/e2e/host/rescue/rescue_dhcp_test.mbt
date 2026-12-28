///|
async test "isolated pre-boot DHCP image and lease behavior across cold boots" {
  let base = @lab.sizes("rescue")
  let active = @lab.sizes("rescue-dhcp")
  assert_true(active.0 - base.0 <= 32768 && active.1 - base.1 <= 40960)
  for medium in ["", "damaged"] {
    let name = if medium == "" { "rescue-dhcp" } else { "rescue-dhcp-metrics" }
    ignore(@lab.sizes(name))
    @lab.isolated(topology=Exclusive, timeout=60000, (group, dir) => {
      rescue_guest(group, dir, name, medium, guest => {
        let link = guest.connect()
        defer link.socket.close()
        @network.check_dhcp(link)
        if medium == "" {
          assert_true(guest.samples.is_empty())
        } else {
          ignore(guest.runtime())
        }
      })
    })
  }
}

///|
async test "browser access over a lease and explicit fixed-address fallback" {
  for
    (name, mode, disk) in [
      ("rescue-metrics", "static", ""),
      ("rescue-dhcp", "dhcp", ""),
      ("rescue-dhcp-metrics", "dhcp", "damaged"),
    ] {
    @lab.isolated(topology=Exclusive, timeout=60000, (group, dir) => {
      rescue_guest(group, dir, name, disk, guest => {
        rescue_page(guest, mode, if disk == "" { "missing" } else { "damaged" })
        if name.has_suffix("metrics") {
          ignore(guest.runtime())
        }
      })
    })
  }
}

///|
async fn exhaust(occupied : Bool) -> Unit {
  @lab.isolated(topology=Exclusive, timeout=90000, (group, dir) => {
    rescue_guest(group, dir, "rescue-dhcp-metrics", "", guest => {
      {
        let link = guest.connect()
        defer link.socket.close()
        if occupied {
          @network.check_occupied(link)
        } else {
          let ips = []
          for n in 1..<5 {
            let ip = link.bind(n, "")
            assert_false(ips.contains(ip))
            ips.push(ip)
          }
        }
      }
      rescue_page(guest, "static", "missing")
      ignore(guest.runtime())
    })
  })
}

///|
async test "a disconnected peer retains its lease and a full pool permits static access" {
  exhaust(false)
}

///|
async test "avoid an occupied address and keep Web Rescue reachable after exhaustion" {
  exhaust(true)
}

///|
async test "a renewal completes while Web Rescue scans a read-only disk" {
  @lab.isolated(topology=Exclusive, timeout=60000, (group, dir) => {
    rescue_guest(group, dir, "rescue-dhcp-metrics", "blank", guest => {
      rescue_page(guest, "dhcp", "unverified")
      ignore(guest.runtime())
    })
  })
}
