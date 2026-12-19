///|
#borrow(path, out)
extern "C" fn read_file(path : Bytes, out : Bytes, capacity : Int32) -> Int32 = "openlepus_diagnostic_read"

///|
/// Fixed kernel observations exclude credentials, settings and process argv.
pub fn diagnostic_path(path : String) -> Bool {
  match path {
    "/proc/uptime"
    | "/proc/meminfo"
    | "/proc/stat"
    | "/proc/filesystems"
    | "/proc/1/net/dev"
    | "/proc/1/net/route" => true
    _ => false
  }
}

///|
fn file_text(path : String) -> String raise {
  guard diagnostic_path(path) else { fail("path is not a diagnostic source") }
  let out = Bytes::make(65537, 0)
  let count = read_file(@utf8.encode(path + "\u0000"), out, out.length())
  guard count >= 0 else {
    fail("diagnostic source unavailable (errno \{-count})")
  }
  guard count <= 65536 else { fail("diagnostic source exceeds 64 KiB") }
  @utf8.decode_lossy(out[:count])
}

///|
pub fn last_lines(text : String, count : Int32) -> String {
  guard count > 0 else { return "" }
  let lines = text.split("\n").to_array()
  let end = if text.has_suffix("\n") {
    lines.length() - 1
  } else {
    lines.length()
  }
  let start = (end - count).max(0)
  lines[start:end].join("\n")
}

///|
async fn files(command : String, path : String) -> Unit {
  if command == "ls" {
    let entries = @fs.readdir("/proc", sort=true)
    for entry in entries[:entries.length().min(256)] {
      println(entry)
    }
    if entries.length() > 256 {
      println("[listing limited to 256 entries]")
    }
  } else {
    let text = file_text(path)
    println(if command == "tail" { last_lines(text, 20) } else { text })
  }
}
