///|
/// Only maintenance translates this exact legacy invocation. Apply the
/// ordinary callback exclusion before interpreting the original path.
fn command_invocation(
  args : Array[String],
  get : (String) -> String?,
) -> (String, Array[String])? {
  let direct = @provider_runtime.direct_selector(args, get)
  if direct is Some(_) && args is ["/sbin/lepus" | "lepus", "shell"] {
    Some(("lsh", []))
  } else {
    direct
  }
}
