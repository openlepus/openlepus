///|
fn begin_upload(
  _action : @rescue.Operation,
  _code : Bytes,
  _length : Int32,
) -> Int32 {
  1
}

///|
fn append(_body : BytesView) -> Bool {
  false
}

///|
fn release() -> Unit {

}

///|
fn apply() -> Unit {

}

///|
fn resource(_kind : Asset) -> Bytes {
  b""
}

///|
fn interactive() -> Bool {
  false
}
