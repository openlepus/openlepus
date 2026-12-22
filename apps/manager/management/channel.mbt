///|
/// Decode one bounded call and validate its peer before reading any body.
pub async fn accept(stream : @raw_fd.RawFdStream) -> @protocol.Call {
  let call = @async.with_timeout(@protocol.HEAD_MS, () => {
    let prefix = stream.read_exactly(@protocol.PREFIX)
    @protocol.Call::decode(
      prefix + stream.read_exactly(@protocol.packet_size(prefix)),
    )
  })
  @channel.check(stream, call.address)
  call
}

///|
pub fn request_body(
  stream : @raw_fd.RawFdStream,
  call : @protocol.Call,
) -> &@io.BinaryReader {
  let body : Body = {
    stream,
    left: call.length,
    controller: @io.BinaryReaderController(),
  }
  body
}

///|
pub async fn respond(stream : @raw_fd.RawFdStream, result : ResultBody) -> Unit {
  @async.with_timeout(@protocol.RESPONSE_MS, () => {
    stream.write(result.head.encode())
    stream.write(result.body)
  })
}

///|
/// A subscription can only read observations. Cancellation closes its reader.
pub async fn events(
  stream : @raw_fd.RawFdStream,
  call : @protocol.Call,
  hub : @feed.Hub,
  lang : @ui.Locale,
) -> Unit {
  guard call.kind is (Observe | Poll) &&
    call.origin == "https://" + call.host &&
    call.mime == "application/json" else {
    return respond(stream, message(lang, 403, LocalOnly))
  }
  match selection(request_body(stream, call)) {
    None => respond(stream, invalid_selection())
    Some(choice) if call.kind is Observe => observe(stream, hub, choice)
    Some(choice) => respond(stream, batch(hub, choice, lang))
  }
}
