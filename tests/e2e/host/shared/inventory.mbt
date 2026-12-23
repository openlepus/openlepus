///|
fn group(
  items : Map[String, Entry],
  paths : Array[String],
  binary : Bytes,
) -> Unit raise {
  guard paths is [first, ..] && items.get(first) is Some(main) else {
    fail("missing command group")
  }
  let names = Set::from_array(paths)
  let mut count = 0
  let mut payload = None
  for name, e in items {
    if e.inode != main.inode {
      continue
    }
    count += 1
    if !names.contains(name) {
      fail(first)
    }
    if e.mode != 0o100755 || e.links != paths.length() {
      fail(name)
    }
    if !e.data.is_empty() {
      if payload is Some(_) {
        fail(first)
      }
      payload = Some(e.data)
    }
  }
  guard count == paths.length() && payload is Some(bytes) else { fail(first) }
  if bytes != binary[:] {
    fail("wrong executable for " + first)
  }
}

///|
pub fn check_commands(
  a : Archive,
  commands : Array[String],
  lepus : Bytes,
  init : Bytes,
  legacy : Bool,
) -> Unit raise {
  let items = a.checked()
  let paths = [..commands, "/sbin/init", "/sbin/nft"]
  if legacy {
    paths.push("/usr/bin/openssl")
  }
  let installed = []
  for name, _ in items {
    if ["/bin/", "/sbin/", "/usr/bin/", "/usr/sbin/"].any(prefix => {
        name.has_prefix(prefix)
      }) {
      installed.push(name)
    }
  }
  paths.sort()
  installed.sort()
  if installed != paths {
    fail("command paths")
  }
  group(items, commands, lepus)
  group(items, ["/init", "/sbin/init"], init)
}

///|
#export_name("command_error")
pub fn command_error(
  a : Archive,
  paths : String,
  lepus : Bytes,
  init : Bytes,
  legacy : Bool,
) -> String {
  check_commands(a, @json.from_json(@json.parse(paths)), lepus, init, legacy) catch {
    err => return err.to_string()
  }
  ""
}

///|
struct SystemFiles {
  files : Map[String, (Int32, Bytes)]
}

///|
#export_name("new_system")
pub fn new_system() -> SystemFiles {
  { files: {}, }
}

///|
#export_name("expect_file")
pub fn expect_file(
  system : SystemFiles,
  path : String,
  mode : Int32,
  data : Bytes,
) -> Unit {
  system.files[path] = (mode, data)
}

///|
fn library(name : String) -> Bool {
  name.has_prefix("/lib/") || name.has_prefix("/usr/lib/")
}

///|
pub fn check_system(
  a : Archive,
  system : SystemFiles,
  commands : Array[String],
) -> Unit raise {
  let items = a.checked()
  let accounted = Set::from_array([..commands, "/init", "/sbin/init"])
  let inodes = Set([])
  for path, expected in system.files {
    guard items.get(path) is Some(file) else { fail("missing " + path) }
    if file.mode != expected.0 || file.links != 1 {
      fail(path)
    }
    if !inodes.insert_and_check(file.inode) {
      fail("shared system inode " + path)
    }
    if file.data != expected.1[:] {
      fail("wrong payload for " + path)
    }
    accounted.insert(path)
  }
  for path, file in items {
    if accounted.contains(path) {
      continue
    }
    if inodes.contains(file.inode) {
      fail("shared system inode " + path)
    }
    if library(path) ||
      (
        (file.mode & 0o170000) == 0o100000 &&
        ((file.mode & 0o111) != 0 || file.data.has_prefix(b"\x7fELF"))
      ) {
      fail("unexpected system file " + path)
    }
  }
}

///|
#export_name("system_error")
pub fn system_error(
  a : Archive,
  system : SystemFiles,
  commands : String,
) -> String {
  check_system(a, system, @json.from_json(@json.parse(commands))) catch {
    err => return err.to_string()
  }
  ""
}

///|
pub fn tf_label(a : Archive) -> String raise {
  let items = a.checked()
  guard items.get("/etc/release") is Some(file) &&
    file.mode == 0o100444 &&
    file.links == 1 else {
    fail("missing or writable TF build label")
  }
  guard file.data.length() <= 41 &&
    @utf8.decode_lossy(file.data).rev_split_once("-") is Some((tag, tail)) &&
    tag.length() >= 1 &&
    tag.length() <= 23 &&
    tag
    .iter()
    .all(c => c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '_' | '.' | '-')) &&
    tail.length() == 17 &&
    tail.has_suffix("\n") &&
    tail[:16].iter().all(c => c is ('a'..<='f' | '0'..<='9')) else {
    fail("invalid TF build label")
  }
  guard items.get("/sbin/lepus") is Some(main) else {
    fail("missing application")
  }
  for _, e in items {
    if e.inode == main.inode && !e.data.is_empty() {
      let hash = @hex.encode(@sha256.sum256(e.data))
      if hash[:16] != tail[:16] {
        fail("TF application does not match build label")
      }
      return "\{tag}-\{tail[:16]}"
    }
  }
  fail("missing application payload")
}

///|
priv struct Links {
  count : Int32
  names : Array[String]
  mut size : Int32
}

///|
pub fn sizes(a : Archive) -> Json raise {
  let groups : Map[String, Links] = Map([])
  let mut files = 0
  for path, e in a.checked() {
    if (e.mode & 0o170000) != 0o100000 {
      continue
    }
    files += 1
    let links = groups
      .get(e.inode)
      .unwrap_or({ count: e.links, names: [], size: 0, })
    guard links.count == e.links else { fail("inconsistent hard link count") }
    if !e.data.is_empty() {
      guard links.size == 0 else { fail("duplicate hard link payload") }
      links.size = e.data.length()
    }
    links.names.push(path)
    groups[e.inode] = links
  }
  let mut payload = 0
  let mut web = 0
  let mut nft = 0
  let result : Map[String, Json] = {
    "files": number(files),
    "inodes": number(groups.length()),
  }
  for _, links in groups {
    guard links.count == links.names.length() else {
      fail("incomplete hard link group")
    }
    payload += links.size
    if links.names.any(path => path.has_prefix("/www/")) {
      web += links.size
    }
    for name in links.names {
      if name == "/sbin/nft" || library(name) {
        nft += links.size
        result["firewall." + @path.Path(name).basename().to_owned()] = number(
          links.size,
        )
        break
      }
    }
  }
  result["payload"] = number(payload)
  result["web"] = number(web)
  result["nft"] = number(nft)
  Json::object(result)
}

///|
#export_name("label_json")
pub fn label_json(a : Archive) -> String {
  let label = tf_label(a) catch {
    err => return str(err.to_string()).stringify()
  }
  Json::array([str(label)]).stringify()
}

///|
#export_name("sizes_json")
pub fn sizes_json(a : Archive) -> String {
  sizes(a).stringify() catch {
    err => str(err.to_string()).stringify()
  }
}

///|
/// Account for every entry on an unprovisioned TF image, including directories
/// and non-executable resources outside the pinned command and library sets.
pub fn check_template(
  a : Archive,
  system : SystemFiles,
  commands : Array[String],
  extra : SystemFiles,
) -> Unit raise {
  let items = a.checked()
  let known = Set::from_array([..commands, "/init", "/sbin/init"])
  for name, _ in system.files {
    known.insert(name)
  }
  for name, entry in items {
    guard entry.fields.length() == 13 &&
      entry.fields[2] == 0 &&
      entry.fields[3] == 0 &&
      entry.data.find(b"-----BEGIN ") is None else {
      fail("invalid TF ownership or private material")
    }
    if known.contains(name) {
      continue
    }
    guard extra.files.get(name) is Some((mode, data)) &&
      entry.mode == mode &&
      entry.links == (if (mode & 0o170000) == 0o040000 { 2 } else { 1 }) &&
      entry.data == data[:] else {
      fail("unexpected TF entry or contents")
    }
    if name == "/dev/console" {
      assert_true(
        entry.fields[9] == 5 && entry.fields[10] == 1,
        msg="wrong TF console",
      )
    }
  }
  for name, _ in extra.files {
    assert_true(items.contains(name) && !known.contains(name))
  }
}
