///|
let retired : Array[String] = [
  "OPENLEPUS_WAN_CLIENT_ID", "OPENLEPUS_WAN_INTERFACE",
]

///|
fn binary(profile : String) -> String {
  @lab.artifact(
    "native/debug/build/openlepus/network/" + profile + "/" + profile + ".exe",
  )
}

///|
/// The shell only sets argv[0]. All executable names and arguments are
/// separate positional parameters, including the login-shell spelling.
async fn entry(
  name : String,
  args : Array[String],
  code : Int32,
  profile~ : String = "providers_production",
  file? : String,
  vars~ : Array[String] = [],
) -> String {
  let result = @async.with_timeout(5000, () => {
    @process.run(
      "env",
      [
        "-u",
        retired[0],
        "-u",
        retired[1],
        ..vars,
        "bash",
        "-c",
        "exec -a \"$0\" \"$@\"",
        name,
        file.unwrap_or(binary(profile)),
        ..args,
      ],
      stdin=Empty,
      stdout=Collect,
      stderr=Collect,
    )
  })
  assert_eq(result.exit_code, code, msg=profile + " " + name)
  let out = result.stdout_text()
  assert_false(out.contains("lepus> "))
  out
}
