///|
async test "Rescue DNS and HTTP after the client's automatic lease renewal" {
  @lab.isolated(topology=Exclusive, (group, dir) => {
    rescue_guest(group, dir, "rescue-dhcp-dns-metrics", "", guest => {
      with_peer(guest, "dns-auto", (peer, _) => {
        async fn read(route : Int32, expected : String) -> Unit {
          let buffer = @buffer.Buffer()
          peer.stream(route, chunk => {
            buffer.write_bytesview(chunk)
            assert_true(buffer.length() <= 32768)
            route != 6 ||
            !@utf8.decode_lossy(buffer.to_bytes()).contains(expected)
          })
          let text = @utf8.decode(buffer.to_bytes())
          assert_true(
            text.has_prefix("HTTP/1.0 200 ") || text.has_prefix("HTTP/1.1 200 "),
          )
          assert_true(text.contains(expected))
        }
        read(2, "No system disk detected")
        while !peer.automatic {
          @async.sleep(50)
        }
        read(2, "No system disk detected")
        read(6, "data: missing idle")
      })
      ignore(guest.runtime())
    })
  })
}

///|
async test "Chrome reaches rescue.test over the ARM64 client's DHCP resolver" {
  for medium in ["", "damaged"] {
    @lab.isolated(topology=Exclusive, timeout=60000, (group, dir) => {
      rescue_guest(
        group,
        dir,
        if medium == "" {
          "rescue-dhcp-dns"
        } else {
          "rescue-dhcp-dns-metrics"
        },
        medium,
        guest => {
          rescue_page(
            guest,
            "dns",
            if medium == "" {
              "missing"
            } else {
              "damaged"
            },
          )
          if medium == "" {
            assert_true(guest.samples.is_empty())
          } else {
            ignore(guest.runtime())
          }
        },
      )
    })
  }
}

///|
async test "the recovery name resolves again before a read-only scan completes" {
  @lab.isolated(topology=Exclusive, timeout=60000, (group, dir) => {
    rescue_guest(group, dir, "rescue-dhcp-dns-metrics", "blank", guest => {
      rescue_page(guest, "dns", "unverified")
      ignore(guest.runtime())
    })
  })
}
