///|
/// The development image uses its own generated command catalog while each
/// service remains a separately admitted process.
async fn main {
  @shell_entry.run(
    dispatch=@development.dispatch,
    names=@shell_commands.names,
    commands=@shell_commands.dispatch,
  )
}
