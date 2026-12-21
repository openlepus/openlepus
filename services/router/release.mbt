///|
fn release_label(body : String) -> String? {
  let label = body.trim().to_owned()
  guard label.length() > 0 &&
    label.length() <= 40 &&
    label
    .iter()
    .all(c => c is ('0'..<='9' | 'a'..<='z' | 'A'..<='Z' | '.' | '_' | '-')) else {
    return None
  }
  Some(label)
}

///|
/// Read the identity packaged into this system without requiring the manager.
pub async fn installed_release() -> String? {
  release_label(@fs.read_text("/etc/release")) catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
}
