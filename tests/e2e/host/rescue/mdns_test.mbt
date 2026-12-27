///|
async test "UEFI answers rescue.local on the leased link over multicast" {
  if @env.get_env_var("OPENLEPUS_RESCUE_MDNS_TEST") != Some("1") {
    return
  }
  rescue_lock.acquire()
  defer rescue_lock.release()
  @lab.isolated((group, dir) => {
    rescue_guest(group, dir, "rescue-dhcp-mdns-tls", "", guest => {
      let link = guest.connect()
      defer link.socket.close()
      let ip = link.bind(1, "")
      let mac = b"\x01\x00\x5e\x00\x00\xfb"
      let dst = b"\xe0\x00\x00\xfb"
      @async.with_timeout(6000, () => {
        let mut announcements = 0
        while announcements < 2 {
          let frame = @network.packet(link.socket)
          if frame.length() < 54 ||
            frame[:6] != mac[:] ||
            frame[23] != 17 ||
            @lab.u16(frame, 34) != 5353 ||
            @lab.u16(frame, 44) != 0x8400 {
            continue
          }
          assert_eq(frame[22], 255)
          assert_true(frame[30:34] == dst[:])
          assert_eq(@lab.u16(frame, 36), 5353)
          announcements += 1
        }
      })
      @network.udp(
        link.socket,
        @network.client(1),
        mac,
        ip,
        dst,
        49156,
        5353,
        @network.question(124, "rescue.local"),
      )
      let reply = link.receive(1, ip, 5353)
      assert_eq(@lab.u16(reply, 0), 124)
      assert_eq(@lab.u16(reply, 6), 1)
      assert_true(reply[reply.length() - 4:] == b"\x0a\x00\x02\x0f"[:])
    })
  })
}
