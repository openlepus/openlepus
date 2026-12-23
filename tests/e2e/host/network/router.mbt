///|
pub async fn wired_router(
  group : @async.TaskGroup,
  dir : String,
  seeded~ : Bool = true,
  reuse~ : Bool = false,
  ro~ : Bool = false,
  small~ : Bool = false,
  handoff~ : Bool = false,
  timeout~ : Int32 = 10000,
  first~ : Bool = false,
  run : async (Link) -> Unit,
) -> Unit {
  let profile = @lab.profile()
  let cpus = @lab.router_cpus()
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
    if handoff {
      "03:01"
    } else {
      "12:01"
    },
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
    Link::new(
      socket,
      if handoff {
        b"\x52\x54\x00\x00\x03\x01"
      } else {
        b"\x52\x54\x00\x00\x12\x01"
      },
      reference=!(profile is ("dhcp" | "native")),
      ethernet_id=!small,
      last=if small { 103 } else { 150 },
      timeout~,
    ),
  )
}
