///|
fn poll_resolver() -> Unit {
  ()
}

///|
fn answer_query(src : UInt32, port : Int32, body : BytesView) -> Unit {
  guard resolve(src, body) is Some(reply) else { return }
  wifi_write(53, src, port, reply, reply.length())
}
