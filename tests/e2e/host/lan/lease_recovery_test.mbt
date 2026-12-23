///|
/// Write the previous boot's file independently from the service codec.
/// Only the first row belongs to the current subnet.
fn archive(n : Int32, count : Int32, seconds : Int32) -> Bytes {
  let out = @buffer.Buffer()
  out.write_bytesview(
    b"OL-DHCP1\x11\x22\x33\x44\x55\x66\x47\x88\x99\xaa\xbb\xcc\xdd\xee\xff\x00",
  )
  out.write_bytesview(Bytes::make(8, 0))
  out.write_bytesview(@lab.word(count))
  fn record(ip : UInt32, mac : Bytes, id : Bytes, name : Bytes) {
    out.write_bytesview(b"\x01")
    out.write_uint_be(ip)
    out.write_bytesview(@lab.word(seconds))
    out.write_bytesview(mac)
    out.write_bytesview(@lab.word(id.length()))
    out.write_bytesview(Bytes::from_array([name.length().to_byte()]))
    out.write_bytesview(id)
    out.write_bytesview(name)
  }
  let mac = @network.client(n)
  record(0x0a2a0064, mac, @lab.join_bytes([b"\x01", mac]), b"")
  let suffix = Bytes::make(1467, 255)
  let name = Bytes::make(255, 97)
  for i in 0..<(count - 1) {
    let index = @lab.word(i)
    record(
      0x0a000001 + i.reinterpret_as_uint(),
      @lab.join_bytes([b"\x02\x00\x00\x00", index]),
      @lab.join_bytes([b"\xff\x00\x00", index, suffix]),
      name,
    )
  }
  out.write_uint_be(@crc32.checksum(out.to_bytes()))
  out.to_bytes()
}

///|
async fn wired_router(
  group : @async.TaskGroup,
  dir : String,
  seeded~ : Bool = true,
  reuse~ : Bool = false,
  ro~ : Bool = false,
  small~ : Bool = false,
  timeout~ : Int32 = 10000,
  first~ : Bool = false,
  run : async (@network.Link) -> Unit,
) -> Unit {
  let profile = @lab.profile()
  let cpus = @env.get_env_var("OPENLEPUS_ROUTER_CPUS").unwrap_or("1")
  let args = @lab.qemu(
    @lab.wired_image(dir),
    "OPENLEPUS_ROLE=router mac80211_hwsim.radios=0 OPENLEPUS_WAN=eth1 OPENLEPUS_LAN=eth0" +
    (if profile == "combined" { "" } else { " OPENLEPUS_SERVICES=" + profile }),
  )
  args.append([
    "-smp",
    if first {
      cpus
    } else if cpus == "1" {
      "2"
    } else {
      "1"
    },
  ])
  @lab.state_disk(args, dir, seeded~, reuse~, ro~)
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
  @lab.link(
    args,
    "wan",
    "11:01",
    "server=on,addr.type=unix,addr.path=" +
    dir +
    (if reuse { "/wan2" } else { "/wan" }),
  )
  @lab.link(
    args,
    "lan",
    "12:01",
    "server=off,addr.type=inet,addr.host=127.0.0.1,addr.port=" +
    listener.local_addr().port.to_string(),
  )
  let mut owners = 0
  let vm = @lab.console(group, args, on_line=line => {
    if line == "startup owner" {
      owners += 1
    }
  })
  defer @async.protect_from_cancel(() => vm.machine.stop())
  ignore(vm.until("^routing ready wan=eth1 lan=eth0$"))
  if !first {
    assert_eq(owners, 1)
  }
  let socket = listener.accept()
  defer socket.close()
  run(
    @network.Link::new(
      socket,
      b"\x52\x54\x00\x00\x12\x01",
      reference=!(profile is ("dhcp" | "native")),
      ethernet_id=!small,
      last=if small { 103 } else { 150 },
      timeout~,
    ),
  )
}

///|
async fn ready_dns(link : @network.Link, n : Int32, address : Bytes) -> Unit {
  let q = b"\x71\x01\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x05ready\x09openlepus\x04test\x00\x00\x10\x00\x01"
  @network.udp(
    link.socket,
    @network.client(n),
    link.gateway,
    address,
    @network.router_ip,
    49156,
    53,
    q,
  )
  let reply = link.receive(n, address, 53)
  assert_eq(@lab.u16(reply, 0), 0x7101)
  assert_eq(reply[3] & 15, 0)
  assert_true(reply[reply.length() - 6:] == b"\x05wired"[:])
}

///|
async fn seed_dir(dir : String) -> String {
  let path = dir + "/seed/dhcp-lan.v1"
  @fs.mkdir(dir + "/seed")
  @fs.write_text(path + ".initialized", "OL-DHCP1")
  path
}

///|
async fn unavailable(condition : String) -> Unit {
  if @lab.profile() is ("native" | "dhcp") {
    isolated(timeout=60000, (group, dir) => {
      let path = seed_dir(dir)
      let ro = condition == "read-only"
      if ro {
        @fs.write_binary(path, archive(3, 1, 2))
      } else if condition == "damaged" {
        @fs.write_text(path, "OL-DHCP1")
      }
      wired_router(group, dir, ro~, link => {
        let address = b"\x0a\x2a\x00\x09"
        link.resolve(1, address)
        for i in 0..<(if ro { 2 } else { 1 }) {
          if i == 1 {
            @async.sleep(3000)
          }
          ignore(link.request(1, "", 1, None, silent=true))
          ready_dns(link, 1, address)
        }
      })
    })
  }
}

///|
async test "missing archive stops grants but preserves local DNS" {
  unavailable("missing")
}

///|
async test "damaged archive stops grants but preserves local DNS" {
  unavailable("damaged")
}

///|
async test "read-only disk stops grants but preserves local DNS" {
  unavailable("read-only")
}

///|
async test "full 4096-slot archive allows DNS during recovery and a durable renewal" {
  if @lab.profile() is ("native" | "dhcp") {
    isolated(timeout=105000, (group, dir) => {
      let path = seed_dir(dir)
      @fs.write_binary(path, archive(1, 4096, 3600))
      @fs.write_text(path + ".tmp", "interrupted")
      wired_router(group, dir, timeout=45000, link => {
        let admin = b"\x0a\x2a\x00\x09"
        link.resolve(2, admin)
        ready_dns(link, 2, admin)
        let first = b"\x0a\x2a\x00\x64"
        let start = @async.now()
        assert_eq(link.request(1, "", 3, Some(first)), first)
        println(
          "Full archive INIT-REBOOT to ACK ms " +
          (@async.now() - start).to_string(),
        )
        link.resolve(1, first)
        ready_dns(link, 1, first)
      })
    })
  }
}

///|
async test "returning client on a cold boot with the original state disk" {
  isolated(timeout=120000, (group, dir) => {
    @fs.mkdir(dir + "/seed")
    @fs.write_text(
      dir + "/seed/settings",
      (
        #|{"wan_mode":"Static","wan":"192.0.2.2","wan_prefix":24,"gateway":"192.0.2.1","resolver":"192.0.2.1","lan":"10.42.0.1","lan_prefix":24,"first":"10.42.0.100","last":"10.42.0.103","allow_http":true}
      ),
    )
    let mut leases = None
    wired_router(group, dir, first=true, small=true, link => {
      let owner = link.bind(1, "")
      let disputed = link.bind(2, "")
      let released = link.bind(3, "", omit_id=true)
      let absent = link.bind(4, "")
      ignore(link.request(2, "", 4, Some(disputed), selected=true))
      ignore(
        link.request(
          3,
          "",
          7,
          Some(released),
          selected=true,
          unicast=true,
          omit_id=true,
        ),
      )
      // Wait for a later ACK before cutting power without a shutdown flush.
      ignore(link.request(1, "", 3, Some(owner), unicast=true))
      leases = Some((owner, disputed, released, absent))
    })
    let (owner, disputed, released, absent) = leases.unwrap()
    wired_router(group, dir, small=true, reuse=true, seeded=false, link => {
      let start = @async.now()
      if link.reference {
        ignore(link.request(1, "", 3, Some(owner), silent=true))
        let fallback = @async.now()
        ignore(link.bind(1, "", requested=owner))
        println(
          "dnsmasq fallback DORA to ARP ms " +
          (@async.now() - fallback).to_string(),
        )
      } else {
        assert_eq(link.request(1, "", 3, Some(owner)), owner)
        link.resolve(1, owner)
      }
      println("INIT-REBOOT to ARP ms " + (@async.now() - start).to_string())
      if !link.reference {
        assert_eq(link.bind(5, "", requested=absent), released)
        ignore(link.request(6, "", 1, Some(disputed), silent=true))
        assert_eq(link.request(4, "", 3, Some(absent)), absent)
      }
    })
  })
}
