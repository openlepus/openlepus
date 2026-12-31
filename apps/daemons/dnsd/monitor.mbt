///|
/// Keep the request path entirely in memory. A failed publication expires
/// on the reader and cannot stop the DNS listener or stall a reload.
async fn Config::monitor(self : Config, server : Server) -> Unit {
  for ;; {
    @router.report_dns(self.binding.subnet, server.stats()) catch {
      err if @async.is_being_cancelled() => raise err
      _ => ()
    }
    @async.sleep(1000)
  }
}
