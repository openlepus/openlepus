///|
async test "native maintenance keeps WAN renewal, gateway probing and Web available" {
  let data = @lab.load(profile + "/boot.cpio")
  ignore(@lab.identity(profile, data, []))
  ignore(@lab.hardware_layout(data))
  let archive = @shared.open_archive(data)
  assert_eq(@shared.audit(archive), [])
  board(
    b => {
      let peer = @lab.upstream(b.group, b.wan)
      @async.with_timeout(45000, () => {
        while peer.acks < 2 {
          @async.sleep(50)
        }
      })
      assert_true(peer.echoes > 0)
      b.web()
      b.enter()
      let requests = peer.requests
      peer.set_enabled(false)
      b.send("ping 192.0.2.2")
      @async.with_timeout(2000, () => {
        while peer.requests == requests {
          @async.sleep(10)
        }
      })
      assert_eq(peer.requests, requests + 1)
      b.send("\u0003")
      let result = b.expect(["^C\r\n\r\u001b[Klepus> "], timeout=5000)
      assert_false(
        result.contains("No reply from") ||
        result.contains("Diagnostic unavailable"),
      )
      peer.set_enabled(true)
      let before = peer.replies
      assert_true(
        b.command("ping 192.0.2.2", "Reply from 192.0.2.2: ").contains(" ms"),
      )
      assert_true(peer.replies > before)
      b.web()
      b.send("exit")
    },
    web=true,
    upstream=true,
  )
}
