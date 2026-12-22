///|
const COOKIE = "__Host-openlepus-session"

///|
pub const CLEAR_COOKIE = "__Host-openlepus-session=; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=0"

///|
const LIFETIME_MS : Int64 = 1800000L

///|
const MAX_SESSIONS = 64

///|
#borrow(dst)
extern "C" fn getrandom(
  dst : FixedArray[Byte],
  size : UInt64,
  flags : UInt32,
) -> Int64 = "getrandom"

///|
/// Private to this HTTPS process. A new listener requires a fresh login,
/// even when the device retains the same certificate and password.
struct Sessions {
  users : String
  active : Map[String, Int64]
  clock : () -> Int64
  mut window : Int64
  mut attempts : Int32
}

///|
pub fn Sessions::new(users : String) -> Sessions {
  {
    users,
    active: Map([]),
    clock: () => @linux.BootTime.milliseconds() catch { _ => -1L },
    window: 0L,
    attempts: 0,
  }
}

///|
fn session_key(cookie : String) -> String? {
  let mut key = None
  for part in cookie.split(";") {
    if part.trim().split_once("=") is Some((name, value)) && name == COOKIE {
      guard key is None && value.length() == 44 else { return None }
      key = Some(value.to_owned())
    }
  }
  key
}

///|
pub fn Sessions::remaining(self : Sessions, cookie : String) -> Int32 {
  let now = (self.clock)()
  guard now >= 0L &&
    session_key(cookie) is Some(key) &&
    self.active.get(key) is Some(end) &&
    end > now else {
    return 0
  }
  (end - now).to_int()
}

///|
pub fn Sessions::sign_out(self : Sessions, cookie : String) -> Unit {
  if session_key(cookie) is Some(key) {
    self.active.remove(key)
  }
}

///|
pub fn Sessions::sign_in(
  self : Sessions,
  body : Bytes,
  cookie : String,
) -> Result[String, Int32] {
  guard body.length() <= 512 else { return Err(413) }
  guard credentials(body) is Some((username, password)) else { return Err(400) }
  let now = (self.clock)()
  guard now >= 0L else { return Err(503) }
  if now >= self.window {
    self.window = now + 10000L
    self.attempts = 0
  }
  guard self.attempts < 8 else { return Err(429) }
  self.attempts += 1
  guard verify(self.users, username, password) else { return Err(401) }

  let expired = self.active
    .iter()
    .filter_map(pair => {
      let (key, end) = pair
      if end <= now {
        Some(key)
      } else {
        None
      }
    })
    .collect()
  for key in expired {
    self.active.remove(key)
  }
  let old = session_key(cookie)
  guard self.active.length() < MAX_SESSIONS ||
    (old is Some(key) && self.active.contains(key)) else {
    return Err(503)
  }
  let bytes = FixedArray::make(32, b'\x00')
  // Fail closed if the kernel has not initialized its random source.
  guard getrandom(bytes, 32UL, 1U) == 32L else { return Err(503) }
  let key = @base64.encode(Bytes::from_array(bytes[:])[:])
  guard !self.active.contains(key) else { return Err(503) }
  self.sign_out(cookie)
  self.active[key] = now + LIFETIME_MS
  Ok(
    COOKIE +
    "=" +
    key +
    "; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=1800",
  )
}

///|
fn nibble(c : Byte) -> Int32? {
  match c {
    b'0'..<=b'9' => Some(c.to_int() - 48)
    b'A'..<=b'F' => Some(c.to_int() - 55)
    b'a'..<=b'f' => Some(c.to_int() - 87)
    _ => None
  }
}

///|
fn form_value(value : StringView) -> Bytes? {
  let raw = @utf8.encode(value)
  let out = @buffer.Buffer(capacity=raw.length())
  for i = 0; i < raw.length(); {
    match raw[i] {
      b'+' => out.write_byte(b' ')
      b'%' => {
        guard i + 2 < raw.length() &&
          nibble(raw[i + 1]) is Some(hi) &&
          nibble(raw[i + 2]) is Some(lo) else {
          return None
        }
        out.write_byte((16 * hi + lo).to_byte())
        continue i + 3
      }
      c => out.write_byte(c)
    }
    continue i + 1
  }
  Some(out.to_bytes())
}

///|
fn credentials(body : Bytes) -> (Bytes, Bytes)? {
  let form = @utf8.decode(body) catch { _ => return None }
  let mut username = None
  let mut password = None
  for field in form.split("&") {
    match field.split_once("=") {
      Some(("username", value)) if username is None => {
        guard form_value(value) is Some(decoded) else { return None }
        username = Some(decoded)
      }
      Some(("password", value)) if password is None => {
        guard form_value(value) is Some(decoded) else { return None }
        password = Some(decoded)
      }
      _ => return None
    }
  }
  guard username is Some(user) && password is Some(pass) else { return None }
  Some((user, pass))
}
