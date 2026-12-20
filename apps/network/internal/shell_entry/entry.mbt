///|
/// Only shell-enabled images link this entry. Each image supplies both its
/// direct catalog and the subset available inside its authenticated shell.
pub async fn run(
  select~ : (Array[String], (String) -> String?) -> (String, Array[String])?,
  dispatch~ : async (String, Array[String], (String, Array[String]) -> Bool) -> Int32?,
  names~ : () -> Array[String],
  commands~ : async (String, Array[String], (String, Array[String]) -> Bool) -> Int32?,
) -> Unit {
  let raw = @env.args()
  if select(raw, @env.get_env_var) is Some((selector, arguments)) {
    if selector is ("lsh" | "-lsh") &&
      !@shell.configure_catalog(names, (name, args) => {
        commands(name, args, (_, _) => false)
      }) {
      @env.exit(64)
    }
    if dispatch(selector, arguments, (name, args) => {
        @provider_runtime.service_candidate(name, args, raw, @env.get_env_var)
      })
      is Some(code) {
      if code != 0 {
        @env.exit(code)
      }
      return
    }
  }
  if @diagnostics.dispatch_legacy(raw, @env.get_env_var) is Some(code) {
    @env.exit(code)
  }
  @provider_runtime.run()
}
