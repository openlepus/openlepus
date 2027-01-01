///|
async fn watch(names : @server.LeaseNames, address : @socket.Addr) -> Unit {
  let lan = address.ip.to_string()
  @router.watch_wired_leases(value => {
    match value {
      Refreshing => names.refresh()
      Current(view) if view.settings.lan == lan =>
        names.replace(
          view.settings,
          view.rows,
          view.epoch,
          view.sampled_at,
          view.valid_until,
        )
      _ => names.clear()
    }
  })
}
