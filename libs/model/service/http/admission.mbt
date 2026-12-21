///|
/// Check the decoded length before forwarding a management request.
pub fn body_error(
  length : Int32,
  install~ : Bool,
  get~ : Bool,
) -> Int32? where {
  proof_ensure: result => {
    match result {
      None =>
        (!get || length == 0) &&
        length <= 50331648 &&
        (install || length <= 8192)
      Some(code) =>
        (code == 413 && length > (if install { 50331648 } else { 8192 })) ||
        (code == 400 && get && length != 0)
    }
  },
} {
  if length > (if install { 48 * 1024 * 1024 } else { 8192 }) {
    Some(413)
  } else if get && length != 0 {
    Some(400)
  } else {
    None
  }
}
