///|
pub fn diagnostic_path(path : String) -> Bool {
  @model.ProcSource::file(path) is Some(_)
}

///|
pub fn last_lines(text : String, count : Int32) -> String {
  @model.last_lines(text, count)
}

///|
fn files(command : String, path : String) -> Unit raise {
  let source = if command == "ls" && path == "/proc" {
    @model.ProcSource::Directory
  } else {
    guard command is ("cat" | "tail") &&
      @model.ProcSource::file(path) is Some(source) else {
      fail("path is not a diagnostic source")
    }
    source
  }
  match @procfiles.sample(source) {
    Content(text) =>
      println(if command == "tail" { last_lines(text, 20) } else { text })
    Limited(text) => {
      println(text)
      println("[listing limited to 256 entries]")
    }
    Missing => fail("diagnostic source missing")
    Denied => fail("diagnostic source access denied")
    Oversized => fail("diagnostic source exceeds 64 KiB")
    Unavailable => fail("diagnostic source unavailable")
  }
}
