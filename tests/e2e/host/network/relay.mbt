///|
/// Keep the browser relay and independent packet client on one isolated LAN.
pub async fn relay(
  group : @async.TaskGroup,
  router : @socket.TcpServer,
  port : String,
  clients : Array[Bytes],
  check_lease~ : Bool = false,
  installed~ : Bool = false,
  on_line~ : (String) -> Unit = _ => (),
  run : async (@socket.Tcp, @lab.Console) -> Unit,
) -> Unit {
  // The host owns the listening port from before QEMU starts. Never release
  // an ephemeral port and ask the router to bind it later.
  let up = @async.with_timeout(10000, () => router.accept())
  defer up.close()
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
  let args = @lab.qemu(
    @lab.artifact("lab.sqfs"),
    "OPENLEPUS_STATION=verify OPENLEPUS_ROLE=client" +
    (if installed { " OPENLEPUS_ORIGIN=verify" } else { "" }),
  )
  @lab.link(
    args,
    "lan",
    "02:02",
    "server=off,addr.type=inet,addr.host=127.0.0.1,addr.port=" +
    listener.local_addr().port.to_string(),
  )
  args.append([
    "-netdev",
    "user,id=host,restrict=on,hostfwd=tcp:127.0.0.1:" + port + "-10.0.2.15:443",
    "-device",
    "virtio-net-device,netdev=host,mac=52:54:00:00:03:01",
  ])
  let relay = @lab.console(group, args, on_line~)
  defer @async.protect_from_cancel(() => relay.machine.stop())
  let down = listener.accept()
  defer down.close()
  let client = @socket.Tcp::connect(listener.local_addr())
  defer client.close()
  let peer = listener.accept()
  defer peer.close()
  @async.with_task_group(sw => {
    switch_lan(sw, up, down, peer, clients, relay_active=() => {
      !relay.machine.stopped
    })
    if check_lease {
      ignore(relay.lease())
    }
    ignore(relay.until("^relay ready$"))
    run(client, relay)
  })
}
