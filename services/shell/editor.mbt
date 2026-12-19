///|
priv enum InputAction {
  Changed
  Submit(String)
  Cancel
  Exit
  Ignore
  Rejected
}

///|
/// ASCII command grammar, bounded line and per-session history.
priv struct Editor {
  mut line : String
  mut cursor : Int32
  history : Array[String]
  mut history_at : Int32
  mut draft : String
  mut escape : Int32
  mut rejected : Bool
}

///|
fn Editor::new() -> Editor {
  {
    line: "",
    cursor: 0,
    history: [],
    history_at: 0,
    draft: "",
    escape: 0,
    rejected: false,
  }
}

///|
fn Editor::replace(self : Editor, line : String) -> Unit {
  self.line = line
  self.cursor = line.length()
}

///|
fn Editor::input(self : Editor, byte : Byte) -> InputAction {
  if byte == b'\x03' {
    self.escape = 0
    self.rejected = false
    self.replace("")
    self.history_at = self.history.length()
    return Cancel
  }
  if self.escape == 1 {
    self.escape = if byte == b'[' { 2 } else { 0 }
    return Ignore
  }
  if self.escape == 2 {
    self.escape = 0
    match byte {
      b'A' => {
        if self.history_at == self.history.length() {
          self.draft = self.line
        }
        if self.history_at > 0 {
          self.history_at -= 1
          self.replace(self.history[self.history_at])
        }
      }
      b'B' => {
        if self.history_at < self.history.length() {
          self.history_at += 1
        }
        self.replace(
          if self.history_at == self.history.length() {
            self.draft
          } else {
            self.history[self.history_at]
          },
        )
      }
      b'C' => self.cursor = (self.cursor + 1).min(self.line.length())
      b'D' => self.cursor = (self.cursor - 1).max(0)
      _ => return Ignore
    }
    return Changed
  }
  match byte {
    b'\x1b' => {
      self.escape = 1
      Ignore
    }
    b'\x03' => {
      self.replace("")
      self.history_at = self.history.length()
      Cancel
    }
    b'\x04' if self.line.is_empty() => Exit
    b'\x15' => {
      self.replace("")
      Changed
    }
    b'\x7f' | b'\x08' => {
      if self.cursor > 0 {
        self.line = self.line[:self.cursor - 1].to_owned() +
          self.line[self.cursor:].to_owned()
        self.cursor -= 1
      }
      Changed
    }
    b'\r' | b'\n' => {
      if self.rejected {
        self.rejected = false
        self.replace("")
        return Rejected
      }
      let line = self.line.trim().to_owned()
      if !line.is_empty() && self.history.last() != Some(line) {
        self.history.push(line)
        if self.history.length() > 32 {
          self.history.remove(0) |> ignore
        }
      }
      self.replace("")
      self.draft = ""
      self.history_at = self.history.length()
      Submit(line)
    }
    b'\t' => {
      let choices = [
        "help", "version", "status", "uptime", "free", "ps", "dmesg", "df", "ls",
        "cat", "tail", "service", "logs", "exit",
      ].filter(name => name.has_prefix(self.line))
      if choices is [choice] {
        self.replace(choice + " ")
      }
      Changed
    }
    _ if byte >= b' ' && byte <= b'~' && self.line.length() < 1024 => {
      self.line = self.line[:self.cursor].to_owned() +
        String::from_array([byte.to_int().to_char().unwrap()]) +
        self.line[self.cursor:].to_owned()
      self.cursor += 1
      Changed
    }
    _ => {
      if byte >= b' ' {
        self.rejected = true
      }
      Ignore
    }
  }
}
