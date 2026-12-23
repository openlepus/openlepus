///|
let scoped_settings =
  #|{"wan_mode":"Static","wan":"192.0.2.2","wan_prefix":24,"gateway":"192.0.2.1","resolver":"192.0.2.1","lan":"10.42.0.1","lan_prefix":24,"first":"10.42.0.100","last":"10.42.0.105","allow_http":true,"reservations":[{"mac":"52:54:00:00:13:32","address":"10.42.0.105"}]}

///|
async fn scope_test(shared : Bool) -> Unit {
  if @lab.profile() != "native" {
    return
  }
  @lab.isolated(timeout=210000, (group, dir) => {
    @fs.mkdir(dir + "/seed")
    @fs.write_text(dir + "/seed/settings", scoped_settings)
    let stations = []
    let mut workers = ""
    let mut station = b""
    let mut moved = b""
    let mut plain = b""
    let mut rival = b""
    let mut id = b""
    let fixed = b"\x0a\x2a\x00\x69"
    fn address(ip : Bytes) {
      "10.42.0." + ip[3].to_string()
    }
    wired_session(
      group,
      dir,
      if shared {
        "scope-shared"
      } else {
        "scope-separate"
      },
      clients=[50, 51, 52, 53, 54],
      last=105,
      check_lease=true,
      radio=true,
      bridge=shared,
      seeded=true,
      browser_timeout=205000,
      on_line=line => {
        if line.has_prefix("station lease=") {
          stations.push(line)
        }
      },
      (vm, link, cmd) => {
        match cmd {
          "settings" => scoped_settings
          "station" => {
            assert_eq(stations.length(), 1)
            let gateway = if shared { "10.42.0.1" } else { "10.43.0.1" }
            let ip = stations[0].split(" ").to_array()[1]
              .strip_prefix("lease=")
              .unwrap()
              .to_owned()
            assert_eq(
              stations[0],
              "station lease=" +
              ip +
              " mask=255.255.255.0 gateway=" +
              gateway +
              " dns=" +
              gateway,
            )
            let octet = @string.parse_int(ip.split(".").last().unwrap())
            if shared {
              assert_true(
                octet >= 100 &&
                octet <= 104 &&
                ip == "10.42.0." + octet.to_string(),
              )
            } else {
              assert_true(
                octet >= 20 &&
                octet <= 80 &&
                ip == "10.43.0." + octet.to_string(),
              )
            }
            station = Bytes::from_array([
              10,
              if shared {
                42
              } else {
                43
              },
              0,
              octet.to_byte(),
            ])
            vm.send("owner-status")
            ignore(
              vm.until(
                if shared {
                  "^owner: lan-dhcp=1 radio-dhcp=0$"
                } else {
                  "^owner: lan-dhcp=1 radio-dhcp=1$"
                },
              ),
            )
            workers = vm.command("dhcp-status")
            let pids = workers.split(" ").to_array()
            assert_true(@string.parse_int(pids[0]) > 1 && pids[0] != pids[1])
            assert_true(
              if shared {
                pids[1] == "0"
              } else {
                @string.parse_int(pids[1]) > 1
              },
            )
            ip
          }
          "unchanged" => {
            assert_eq(vm.command("dhcp-status"), workers)
            ""
          }
          "restart-radio" => {
            ignore(vm.command("stop-radio-dhcp"))
            @async.with_timeout(30000, () => {
              for ;; {
                let next = vm.command("dhcp-status")
                let pids = next.split(" ").to_array()
                assert_eq(pids[0], workers.split(" ").to_array()[0])
                if next != workers && @string.parse_int(pids[1]) > 1 {
                  workers = next
                  break
                }
                @async.sleep(150)
              }
            })
            ""
          }
          "fill" => {
            ignore(link.request(50, "", 1, None, identifier=id, silent=true))
            let changed = link.bind(51, "", requested=moved)
            assert_eq(link.bind(52, "", omit_id=true, seconds=3600), plain)
            rival = link.bind(53, "", omit_id=true, requested=fixed, seconds=10)
            assert_not_eq(rival, fixed)
            ignore(link.request(54, "", 1, None, silent=true))
            assert_eq(link.bind(50, ""), fixed)
            [moved, changed, plain, rival, fixed].map(address).join(" ")
          }
          "reuse" => {
            assert_eq(link.bind(54, ""), rival)
            ""
          }
          "restored" => {
            assert_eq(stations, [stations[0], stations[0]])
            ""
          }
          _ => {
            guard cmd.strip_prefix("move ") is Some(mac) else {
              fail("unexpected scope command")
            }
            id = @hex.decode("01" + mac.to_owned().replace_all(old=":", new=""))
            plain = link.bind(52, "Reader", omit_id=true)
            link.lookup(52, plain, "reader", Some(plain))
            let old = if shared { Some(station) } else { None }
            link.lookup(52, plain, "openlepus-station", old)
            moved = link.bind(51, "Moved", identifier=id, seconds=3600)
            assert_eq(moved == station, shared)
            link.lookup(52, plain, "moved", Some(moved))
            link.lookup(52, plain, "openlepus-station", None, previous=station)
            link.lookup(52, plain, "reader", Some(plain))
            link.lookup(52, plain, "openlepus-station", None)
            assert_eq(
              link.request(
                51,
                "Moved",
                3,
                Some(moved),
                unicast=true,
                identifier=id,
              ),
              moved,
            )
            address(moved)
          }
        }
      },
    )
  })
}

///|
async test "Ethernet and simulated Wi-Fi leases on a shared LAN" {
  scope_test(true)
}

///|
async test "Ethernet and simulated Wi-Fi leases on separate LANs" {
  scope_test(false)
}
