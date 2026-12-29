///|
pub fn fingerprint(body : Bytes) -> String {
  let digest = @sha256.Digest::new()
  for byte in body {
    digest.write(byte)
  }
  digest.check_sum()
}

///|
/// Identify the decoded representation shared by gzip and identity.
pub fn versioned(path : String, body : Bytes) -> String {
  "/assets/" + fingerprint(body) + path
}

///|
/// Locate a file produced on the build host. Guest paths are fixed by the image.
pub fn path(relative : String) -> String {
  let root = @env.get_env_var("OPENLEPUS_BUILD_DIR")
    .filter(p => !p.is_empty())
    .unwrap_or("_build")
  "\{root}/\{relative}"
}

///|
const REVISION = "<meta name=\"ui-revision\" content=\""

///|
pub fn stamp(html : String, revision : String) -> String {
  html.replace(old="<head>", new="<head>" + REVISION + revision + "\">")
}

///|
pub fn revision(html : Bytes) -> String {
  let start = @utf8.decode_lossy(html[:html.length().min(256)])
  guard start.split_once(REVISION) is Some((_, rest)) &&
    rest.split_once("\"") is Some((key, _)) &&
    key.length() == 64 &&
    key.iter().all(c => c.is_ascii_hexdigit()) else {
    return ""
  }
  key.to_owned()
}
