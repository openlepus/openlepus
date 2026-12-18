///|
/// Keep the request path entirely in memory. A failed publication expires
/// on the reader and cannot stop the DNS listener or stall a reload.
async fn Config::monitor(self : Config, forwarder : @dns.Forwarder) -> Unit {
  let subnet : @service.Subnet = if self.source is LocalOnly {
    Radio
  } else {
    Lan
  }
  for ;; {
    @router.report_dns(subnet, forwarder.stats()) catch {
      err if @async.is_being_cancelled() => raise err
      _ => ()
    }
    @async.sleep(1000)
  }
}
