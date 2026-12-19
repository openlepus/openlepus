///|
/// Extract an argv-zero selector; this never establishes service authority.
/// Callback markers, including incomplete ones, stay on the callback path.
pub fn direct_selector(
  args : Array[String],
  get : (String) -> String?,
) -> (String, Array[String])? {
  guard get("OPENLEPUS_WAN_CLIENT_ID") is None &&
    get("OPENLEPUS_WAN_INTERFACE") is None else {
    return None
  }
  guard args is [program, .. rest] else { return None }
  let name = program
    .rev_split_once("/")
    .map(pair => pair.1.to_owned())
    .unwrap_or(program)
  Some((name, rest.to_owned()))
}

///|
/// A preliminary service gate only checks the exact candidate invocation.
/// Each generated handler must still perform its full privileged admission.
pub fn service_candidate(
  name : String,
  args : Array[String],
  raw : Array[String],
  get : (String) -> String?,
) -> Bool {
  guard get("OPENLEPUS_WAN_CLIENT_ID") is None &&
    get("OPENLEPUS_WAN_INTERFACE") is None &&
    raw is [path, .. rest] else {
    return false
  }
  path == "/sbin/" + name && rest.to_owned() == args
}
