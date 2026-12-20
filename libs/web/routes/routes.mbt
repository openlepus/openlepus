///|
pub(all) enum Verb {
  Get
  Post
  Other
}

///|
/// Each adapter owns its additional reads and all operation permissions.
#derive(Eq, Debug)
pub(all) enum Route {
  Home
  Mark
  Transfer
  OtherGet
  Submit
  MethodNotAllowed
}

///|
/// Linux compares its complete string target. Firmware compares a borrowed
/// byte path with constants supplied by the page generator. Neither needs
/// to re-encode the request or normalize the other parser's query handling.
fn[T : Eq] select(
  verb : Verb,
  path : T,
  home~ : T,
  mark~ : T,
  transfer~ : T,
  serve_transfer~ : Bool,
) -> Route {
  match verb {
    Other => MethodNotAllowed
    Post => Submit
    Get =>
      if path == home {
        Home
      } else if path == mark {
        Mark
      } else if serve_transfer && path == transfer {
        Transfer
      } else {
        OtherGet
      }
  }
}

///|
pub fn dashboard(verb : Verb, target : String) -> Route {
  select(
    verb,
    target,
    home="/",
    mark=@assets.MARK_PATH,
    transfer=@assets.TRANSFER_PATH,
    serve_transfer=true,
  )
}

///|
pub fn rescue(
  verb : BytesView,
  path : BytesView,
  mark~ : BytesView,
  transfer~ : BytesView,
  serve_transfer~ : Bool,
) -> Route {
  let parsed : Verb = if verb == b"GET"[:] {
    Get
  } else if verb == b"POST"[:] {
    Post
  } else {
    Other
  }
  select(parsed, path, home=b"/"[:], mark~, transfer~, serve_transfer~)
}
