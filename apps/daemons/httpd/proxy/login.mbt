///|
fn login_reply(
  sessions : @auth.Sessions,
  call : @protocol.Call,
  cookie : String,
  body : Bytes,
) -> @protocol.LocalReply {
  if call.target == @protocol.LOGOUT {
    sessions.sign_out(cookie)
    return @protocol.LocalReply::redirect(
      @protocol.LOGIN,
      cookie=@auth.CLEAR_COOKIE,
    )
  }
  if call.kind is Read {
    return if sessions.remaining(cookie) > 0 {
      @protocol.LocalReply::redirect("/")
    } else {
      @protocol.LocalReply::sign_in(call.english, 200)
    }
  }
  match sessions.sign_in(body, cookie) {
    Ok(fresh) => @protocol.LocalReply::redirect("/", cookie=fresh)
    Err(status) => @protocol.LocalReply::sign_in(call.english, status)
  }
}
