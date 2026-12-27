///|
let watchdog_ready = "init: watchdog mtk-wdt single-stage timeout=30s interval=5s"

///|
/// Read TOPRGU independently of Linux. The monitor never resets the board.
async fn registers(port : String, recovered : Bool) -> Unit {
  @async.with_timeout(5000, () => {
    let s = @socket.Tcp::connect(@socket.Addr::parse("127.0.0.1:" + port))
    defer s.close()
    async fn read() -> Json {
      for ;; {
        let bytes : Array[Byte] = []
        while bytes.length() < 8192 {
          let c = s.read_exactly(1)[0]
          if c == 10 {
            break
          }
          bytes.push(c)
        }
        let line = @utf8.decode(Bytes::from_array(bytes))
        let msg = @json.parse(line)
        if msg is { "event": _, .. } {
          continue
        }
        break msg
      }
    }
    assert_true(read() is { "QMP": _, .. })
    s.write(b"{\"execute\":\"qmp_capabilities\"}\n")
    assert_true(read() is { "return": _, .. })
    s.write(
      b"{\"execute\":\"human-monitor-command\",\"arguments\":{\"command-line\":\"xp /4wx 0x1001c000\"}}\n",
    )
    guard read() is { "return": String(text), .. } &&
      text.split("1001c000:").to_array() is [_, values] &&
      fields(values) is [mode, length, _, status] else {
      fail("expected four TOPRGU registers")
    }
    assert_eq(@string.parse_int64(mode, radix=0) & 73L, 1L)
    assert_eq(@string.parse_int64(length, radix=0) >> 5, 1920L)
    assert_eq(
      @string.parse_int64(status, radix=0) >> 30,
      if recovered {
        2L
      } else {
        0L
      },
    )
  })
}

///|
async test "hardware watchdog restores DNS and DHCP after stalled supervision and blocked PID 1" {
  card(
    "watchdog",
    dir => {
      @lab.production(dir, "device-watchdog", "watchdog-init")
      assert_true(
        @lab.load("device-watchdog/boot.cpio").find(
          @lab.load("aarch64/device-init"),
        )
        is None,
      )
      let qmp = @lab.free_port()
      boot(
        dir,
        b => {
          registers(qmp, false)
          let first = link(b)
          let address = first.bind(10, "Desk")
          first.lookup(10, address, "desk", Some(address))
          first.socket.close()
          let mut seq = 100
          async fn restored() -> Unit {
            seq += 100
            let l = link(b, seq~)
            defer l.socket.close()
            l.resolve(10, address)
            l.lookup(10, address, "desk", Some(address))
            ignore(l.request(10, "Desk", 3, Some(address)))
          }
          @async.sleep(35000)
          restored()
          for fault in ["supervisor", "init"] {
            b.log.allowed += 1
            b.send(fault)
            if fault == "supervisor" {
              ignore(
                b.expect(["watchdog lab: supervisor stalled"], timeout=15000),
              )
              ignore(
                b.expect(["init: watchdog supervision stalled"], timeout=25000),
              )
            } else {
              ignore(b.expect(["watchdog lab: PID 1 blocked"], timeout=15000))
            }
            ignore(
              b.expect(
                [
                  "mtk-toprgu: watchdog timeout, resetting system", "BROM: SD boot",
                ],
                err=true,
                timeout=60000,
              ),
            )
            ignore(
              b.expect(
                [
                  "BL2: ", "mt7986-sdmmc-ddr4", "Detected DRAM size: 2048MB", "BL31: v",
                  "Model: BananaPi BPi-R3", "mmc0 is current device", ..linux, watchdog_ready,
                  "BPI-R3 microSD state and switch ports ready", "routing ready wan=wan lan=br-lan",
                ],
              ),
            )
            assert_eq(b.log.boots, b.log.allowed + 1)
            assert_eq(b.log.resets, b.log.allowed)
            registers(qmp, true)
            restored()
          }
          @async.sleep(35000)
          restored()
        },
        qmp~,
      )
    },
    deadline=480000,
  )
}
