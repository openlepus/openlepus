///|
#borrow(path, out)
extern "C" fn read_file(path : Bytes, out : Bytes, capacity : Int32) -> Int32 = "openlepus_diagnostic_read"

///|
fn list_directory(path : Bytes, out : Bytes, capacity : Int32) -> Int32 {
  raw_names(path, out, capacity, 256)
}

///|
#borrow(path, out)
extern "C" fn raw_names(
  path : Bytes,
  out : Bytes,
  capacity : Int32,
  limit : Int32,
) -> Int32 = "openlepus_proc_list"

///|
/// Linux errno remains inside this adapter. No partial file is returned.
fn reading(
  source : @model.ProcSource,
  out : Bytes,
  count : Int32,
) -> @model.ProcReading {
  match count {
    -2 => return Missing
    -1 | -13 => return Denied
    -75 => return Oversized
    _ if count < 0 || count > out.length() => return Unavailable
    _ => ()
  }
  if source == Directory {
    guard count > 0 else { return Unavailable }
    let text = @utf8.decode_lossy(out[1:count])
    if text.contains("\n") {
      return Oversized
    }
    let names = text
      .split("\u0000")
      .filter(s => !s.is_empty())
      .map(s => s.to_owned())
      .to_array()
    names.sort()
    let listing = names.join("\n")
    return if out[0] == 1 { Limited(listing) } else { Content(listing) }
  }
  guard count <= 65536 else { return Oversized }
  Content(@utf8.decode_lossy(out[:count]))
}

///|
/// Only fixed kernel sources can be sampled, even by a non-HTTP caller.
pub fn sample(source : @model.ProcSource) -> @model.ProcReading {
  let path = @utf8.encode(source.path() + "\u0000")
  let out = Bytes::make(65537, 0)
  let count = if source == Directory {
    list_directory(path, out, out.length())
  } else {
    read_file(path, out, out.length())
  }
  reading(source, out, count)
}
