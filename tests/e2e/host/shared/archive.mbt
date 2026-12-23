///|
priv struct Entry {
  name : String
  mode : Int32
  links : Int32
  inode : String
  offset : Int32
  data : BytesView
  fields : Array[UInt32]
}

///|
/// A borrowed view of each payload keeps large initramfs images out of JSON.
struct Archive {
  items : Map[String, Entry]
  error : String
}

///|
fn align(n : Int32) -> Int32 {
  (n + 3) & -4
}

///|
fn parse_newc(raw : Bytes) -> Map[String, Entry] raise {
  guard raw.length() <= 256 * 1024 * 1024 else {
    fail("archive exceeds audit limit")
  }
  let items : Map[String, Entry] = Map([])
  let mut pos = 0
  while pos < raw.length() {
    guard pos + 110 <= raw.length() && raw[pos:pos + 6] == b"070701"[:] else {
      fail("invalid newc header")
    }
    let fields = []
    for i in 0..<13 {
      let start = pos + 6 + 8 * i
      let value = @utf8.decode(raw[start:start + 8])
      guard value.iter().all(c => c is ('0'..<='9' | 'a'..<='f' | 'A'..<='F')) else {
        fail("invalid newc number")
      }
      fields.push(@string.parse_uint(value, radix=16))
    }
    let len = fields[11].reinterpret_as_int()
    let begin = pos + 110
    guard len >= 1 && len <= 4096 && begin + len <= raw.length() else {
      fail("invalid newc name")
    }
    let filename = raw[begin:begin + len - 1]
    guard raw[begin + len - 1] == 0 && filename.find(b"\x00") is None else {
      fail("invalid newc name terminator")
    }
    let path = @utf8.decode(filename)
    let offset = align(begin + len)
    let size = fields[6].reinterpret_as_int()
    guard size >= 0 &&
      size <= raw.length() - offset &&
      align(offset + size) <= raw.length() else {
      fail("truncated newc data")
    }
    pos = align(offset + size)
    if path == "TRAILER!!!" {
      guard size == 0 else { fail("invalid newc trailer") }
      for i in pos..<raw.length() {
        if raw[i] != 0 {
          fail("unexpected trailing archive data")
        }
      }
      return items
    }
    let parts = path
      .split("/")
      .filter(p => p != "" && p != ".")
      .map(p => p.to_owned())
      .to_array()
    guard !path.has_prefix("/") &&
      !parts.contains("..") &&
      (!parts.is_empty() || path == ".") else {
      fail("unsafe newc path")
    }
    let name = "/" + parts.join("/")
    if items.contains(name) {
      fail("duplicate newc path")
    }
    if items.length() >= 65536 {
      fail("too many archive entries")
    }
    items[name] = {
      name,
      mode: fields[1].reinterpret_as_int(),
      links: fields[4].reinterpret_as_int(),
      inode: "\{fields[7]}:\{fields[8]}:\{fields[0]}",
      offset,
      data: raw[offset:offset + size],
      fields,
    }
  }
  fail("missing newc trailer")
}

///|
#export_name("open_archive")
pub fn open_archive(raw : Bytes) -> Archive {
  let items = parse_newc(raw) catch {
    err => return { items: {}, error: err.to_string(), }
  }
  { items, error: "", }
}

///|
fn Archive::checked(self : Archive) -> Map[String, Entry] raise {
  if self.error != "" {
    fail(self.error)
  }
  self.items
}

///|
pub fn inode(a : Archive, name : String) -> String raise {
  a.checked()[name].inode
}

///|
#export_name("archive_index")
pub fn archive_index(a : Archive) -> String {
  if a.error != "" {
    return Json::string(a.error).stringify()
  }
  let rows = []
  for _, e in a.items {
    let f = e.fields
    let row : Json = {
      "name": str(e.name),
      "mode": number(e.mode),
      "nlink": number(e.links),
      "inode": str(e.inode),
      "uid": Json::number(f[2].to_double()),
      "gid": Json::number(f[3].to_double()),
      "rdevMajor": Json::number(f[9].to_double()),
      "rdevMinor": Json::number(f[10].to_double()),
      "offset": number(e.offset),
      "length": number(e.data.length()),
    }
    rows.push(row)
  }
  Json::array(rows).stringify()
}

///|
fn busy_name(name : String) -> Bool {
  let base = @path.Path(name).basename().to_owned().to_lower()
  base == "busybox" ||
  base.has_prefix("busybox-") ||
  base.has_prefix("busybox.")
}

///|
fn resolve(
  items : Map[String, Entry],
  busy : Set[String],
  path : String,
  check_busy : Bool,
) -> Bool raise {
  let mut name = path
  for _ in 0..<64 {
    if check_busy && busy_name(name) {
      return true
    }
    guard items.get(name) is Some(e) else { return false }
    match e.mode & 0o170000 {
      0o100000 =>
        return if check_busy {
          busy.contains(e.inode)
        } else {
          (e.mode & 0o111) != 0
        }
      0o120000 => {
        let data = e.data
        let target = if !data.is_empty() && data[data.length() - 1] == 0 {
          data[:data.length() - 1]
        } else {
          data
        }
        guard !target.is_empty() && target.find(b"\x00") is None else {
          fail("invalid symlink target")
        }
        let link = @path.Path(@utf8.decode(target))
        let absolute = if link.is_absolute() {
          link
        } else {
          @path.Path(name).dirname().join(link)
        }
        name = absolute.normalize().to_string()
      }
      _ => return false
    }
  }
  fail("invalid symlink chain")
}

///|
fn mentions_busybox(script : String) -> Bool {
  let mut word = StringBuilder()
  for c in script.iter() {
    if c is ('A'..<='Z' | 'a'..<='z' | '0'..<='9' | '_') {
      word.write_char(c)
    } else {
      if word.to_string().to_lower() == "busybox" {
        return true
      }
      word = StringBuilder()
    }
  }
  word.to_string().to_lower() == "busybox"
}

///|
pub fn audit(a : Archive) -> Json raise {
  let items = a.checked()
  let busy = Set([])
  let found : Array[(String, String)] = []
  for name, e in items {
    let regular = (e.mode & 0o170000) == 0o100000
    if busy_name(name) {
      found.push((name, "busybox-named entry"))
      if regular {
        busy.insert(e.inode)
      }
    }
    if regular &&
      e.data.has_prefix(b"\x7fELF") &&
      e.data.find(b"BusyBox v") is Some(_) {
      found.push((name, "busybox ELF signature"))
      busy.insert(e.inode)
    }
  }
  for name, e in items {
    let kind = e.mode & 0o170000
    if kind == 0o120000 && resolve(items, busy, name, true) {
      found.push((name, "link to busybox"))
    }
    if kind != 0o100000 {
      continue
    }
    if e.links > 1 && busy.contains(e.inode) && !busy_name(name) {
      found.push((name, "hard link to busybox"))
    }
    if (e.mode & 0o111) == 0 || !e.data.has_prefix(b"#!") {
      continue
    }
    guard e.data.length() <= 1024 * 1024 else {
      fail("script exceeds audit limit")
    }
    let script = @utf8.decode_lossy(e.data)
    let head = script.split("\n").next().unwrap()[2:]
      .trim()
      .to_owned()
      .replace_all(old="\t", new=" ")
    let args = head
      .split(" ")
      .filter(x => !x.is_empty())
      .map(x => x.to_owned())
      .to_array()
    let interpreter = args.get(0).unwrap_or("")
    if !interpreter.has_prefix("/") || !resolve(items, busy, interpreter, false) {
      found.push((name, "script interpreter absent"))
    }
    if mentions_busybox(script) ||
      (interpreter.has_prefix("/") && resolve(items, busy, interpreter, true)) {
      found.push((name, "script depends on busybox"))
    }
    let programs = if @path.Path(interpreter).basename() == "env" {
      args[1:].to_owned()
    } else {
      [interpreter]
    }
    if programs.any(p => @path.Path(p).basename() is ("sh" | "ash" | "bash")) {
      found.push((name, "script requires a shell"))
    }
  }
  found.sort()
  Json::array(
    found.map(row => ({ "name": str(row.0), "reason": str(row.1) } : Json)),
  )
}

///|
#export_name("audit_json")
pub fn audit_json(a : Archive) -> String {
  audit(a).stringify() catch {
    err => str(err.to_string()).stringify()
  }
}

///|
/// Guest callers may deliberately edit a decoded inventory before verification.
/// Pass the current entries, retaining the original payload views.
#export_name("new_inventory")
pub fn new_inventory() -> Archive {
  { items: Map([]), error: "", }
}

///|
#export_name("put_entry")
pub fn put_entry(
  a : Archive,
  name : String,
  mode : Int32,
  links : Int32,
  inode : String,
  data : Bytes,
) -> Unit {
  a.items[name] = {
    name,
    mode,
    links,
    inode,
    data: data[:],
    fields: Array::make(13, 0U),
    offset: 0,
  }
}

///|
/// List checked paths without converting archive payloads to JSON.
pub fn Archive::paths(self : Archive) -> Array[String] raise {
  self.checked().keys().map(name => name[1:].to_owned()).to_array()
}
