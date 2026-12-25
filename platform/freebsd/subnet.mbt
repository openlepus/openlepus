///|
fn subnet() -> Int32 {
  match @env.get_env_var("SUBNET") {
    Some("42") => 42
    Some("43") => 43
    Some("44") => 44
    _ => @env.exit(2)
  }
}
