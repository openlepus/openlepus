///|
pub fn message(
  lang : @ui.Locale,
  status : Int32,
  key : @ui.Message,
  operation~ : String? = None,
) -> ResultBody {
  let body = @utf8.encode(lang.text(key))
  let head = @protocol.Answer::new(
    status,
    body.length(),
    mime="text/plain; charset=utf-8",
    lang=lang.tag(),
    code=key.code(),
    params=@json.ToJson::to_json(key.params()).stringify(),
    operation=operation.unwrap_or(""),
  )
  { head, body, }
}

///|
const REQUEST_TIMEOUT_MS = 4000

///|
pub async fn read_body(conn : &@io.BinaryReader, limit~ : Int32) -> Bytes? {
  @async.with_timeout(REQUEST_TIMEOUT_MS, () => {
    let buf = @buffer.Buffer()
    while conn.read() is Some(chunk) {
      guard chunk.length() <= limit - buf.length() else { return None }
      buf.write_bytesview(chunk)
    }
    Some(buf.to_bytes())
  })
}
