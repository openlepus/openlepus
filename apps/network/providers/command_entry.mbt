///|
/// Select a command without authorizing it. A marked or partially marked WAN
/// callback must go to the callback admission path instead.
fn command_invocation(
  args : Array[String],
  get : (String) -> String?,
) -> (String, Array[String])? {
  guard get("OPENLEPUS_WAN_CLIENT_ID") is None &&
    get("OPENLEPUS_WAN_INTERFACE") is None else {
    return None
  }
  match args {
    ["/sbin/lepus" | "lepus", "shell"] => Some(("lsh", []))
    [program, .. rest] => {
      let name = program
        .rev_split_once("/")
        .map(pair => pair.1.to_owned())
        .unwrap_or(program)
      Some((name, rest.to_owned()))
    }
    _ => None
  }
}
