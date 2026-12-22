///|
pub const LOGIN = "/login"

///|
pub const LOGOUT = "/logout"

///|
pub struct LocalReply {
  status : Int32
  fields : Array[@header.Header]
  body : Bytes
}

///|
pub fn LocalReply::redirect(path : String, cookie~ : String = "") -> LocalReply {
  let fields = secure_fields()
  fields.push(@header.Header::of("location", path))
  if !cookie.is_empty() {
    fields.push(@header.Header::of("set-cookie", cookie))
  }
  { status: 303, fields, body: b"", }
}

///|
pub fn LocalReply::sign_in(english : Bool, status : Int32) -> LocalReply {
  let (lang, title, user, password, check) = if english {
    (
      "en", "Sign in", "Username", "Password", "Check the HTTPS certificate against your setup card before signing in.",
    )
  } else {
    (
      "zh-CN", "登录", "帐号", "密码", "登录前请对照设备设置卡核对 HTTPS 证书。",
    )
  }
  let message = match (status, english) {
    (200, _) => ""
    (401, true) => "The username or password is incorrect."
    (401, false) => "帐号或密码不正确。"
    (429, true) => "Too many attempts. Wait a few seconds and try again."
    (429, false) => "尝试过于频繁，请稍后重试。"
    (503, true) => "Sign-in is temporarily unavailable. Try again shortly."
    (503, false) => "暂时无法登录，请稍后重试。"
    (_, true) => "The form could not be read. Enter your credentials again."
    (_, false) => "无法读取表单，请重新输入帐号和密码。"
  }
  let notice = if message.is_empty() {
    ""
  } else {
    "<p role=\"alert\">" + message + "</p>"
  }
  let page =
    $|<!doctype html>
    $|<html lang="\{lang}"><meta charset="utf-8">
    $|<meta name="viewport" content="width=device-width, initial-scale=1">
    $|<title>\{title} · OpenLepus OS</title>
    $|<style>
    $|  :root{color-scheme:light dark;font:1rem/1.5 system-ui,sans-serif}
    $|  body{margin:0;padding:1rem}main{max-inline-size:25rem;margin:10vh auto}
    $|  form,label{display:grid;gap:.375rem}
    $|  form{gap:1rem}
    $|  input,button{font:inherit;padding:.5rem;min-block-size:2.75rem;min-inline-size:0;inline-size:100%;box-sizing:border-box}
    $|</style>
    $|<main><p>OpenLepus OS</p><h1>\{title}</h1><p>\{check}</p>\{notice}
    $|<form method="post" action="/login">
    $|  <label>\{user}<input name="username" value="openlepus" autocomplete="username" required></label>
    $|  <label>\{password}<input name="password" type="password" autocomplete="current-password" required></label>
    $|  <button type="submit">\{title}</button>
    $|</form></main></html>
  let fields = secure_fields()
  if status == 429 {
    fields.push(@header.Header::of("retry-after", "10"))
  }
  for
    (key, value) in [
      ("content-type", "text/html; charset=utf-8"),
      ("content-language", lang),
      (
        "content-security-policy", "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'",
      ),
      ("referrer-policy", "same-origin"),
      ("x-content-type-options", "nosniff"),
    ] {
    fields.push(@header.Header::of(key, value))
  }
  { status, fields, body: @utf8.encode(page), }
}

///|
pub fn LocalReply::http1(self : LocalReply) -> Bytes {
  @http1.Response::of(
    self.status,
    fields=self.fields,
    body=Sized(self.body.length()),
    keep_alive=false,
  ).encode() +
  self.body
}

///|
pub fn LocalReply::http2(self : LocalReply) -> Array[@header.Header] {
  [
    @header.Header::of(":status", self.status.to_string()),
    @header.Header::of("content-length", self.body.length().to_string()),
    ..self.fields,
  ]
}
