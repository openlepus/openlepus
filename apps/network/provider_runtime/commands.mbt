///|
/// Extract an argv-zero selector; this never establishes service authority.
/// Retired WAN callback markers, including incomplete ones, are rejected.
pub fn direct_selector(
  args : Array[String],
  get : (String) -> String?,
) -> (String, Array[String])? {
  guard !@roles.has_wan_callback(get) else { return None }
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
  guard !@roles.has_wan_callback(get) && raw is [path, .. rest] else {
    return false
  }
  path == "/sbin/" + name && rest.to_owned() == args
}
