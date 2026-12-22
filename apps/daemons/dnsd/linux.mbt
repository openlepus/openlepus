///|
/// Cache lifetimes, deadlines and observation times share the boot clock.
fn now_ms() -> Int64 raise {
  @linux.BootTime.milliseconds()
}

///|
pub using @server {type Server}

///|
/// Keep the lease subscription and BOOTTIME sample in the Linux adapter.
pub async fn serve(
  listen : @socket.Addr,
  records : Array[@dns.Record],
  upstream : String?,
  ready : async (Server) -> Unit,
  local_only~ : Bool = false,
  lease_names~ : Bool = false,
  alternate? : String,
) -> Unit {
  let source = if lease_names { Some(watch) } else { None }
  @server.serve(
    listen,
    records,
    upstream,
    ready,
    local_only~,
    clock=now_ms,
    watch?=source,
    alternate?,
  )
}
