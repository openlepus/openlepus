///|
fn resolve(src : UInt32, body : BytesView) -> Bytes? {
  guard src >= pool.first && src <= pool.last else { return None }
  let reply = @dns.local_reply(body, records[:], tcp=false)
  if reply is Some(_) {
    answers.val += 1
  }
  reply
}
