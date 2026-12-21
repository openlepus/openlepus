///|
/// Even with 31 HTTP/1.1 clients and a multiplexed connection, keep
/// concurrent calls below the Manager's 64 handlers.
/// Advertise the same connection limit that dispatch enforces.
pub const MAX_STREAMS : Int32 = 16

///|
/// Every observation also occupies one call slot. Leave room for other
/// requests both on its own connection and across the HTTPS worker.
pub(all) enum StreamPool {
  Calls
  Observers
}

///|
pub fn StreamPool::permits(
  self : StreamPool,
  on_link : Int32,
  total : Int32,
) -> Bool where {
  proof_require: within_pool(self, on_link, total),
  proof_ensure: ok => ok == within_pool(self, on_link + 1, total + 1),
  proof_ensure: ok => {
    match self {
      Calls => ok == (on_link < 16 && total < 32)
      Observers => ok == (on_link < 10 && total < 20)
    }
  },
} {
  match self {
    Calls => total < 32 && on_link < MAX_STREAMS
    Observers => on_link < 10 && total < 20
  }
}
