///|
/// Real workers share the service ELF with the controller and the manager.
/// Each process enters one role. The synthetic profiles remain separate builds.
async fn main {
  @shell_entry.run(
    select=command_invocation,
    dispatch=@maintenance.dispatch,
    names=@shell_commands.names,
    commands=@shell_commands.dispatch,
  )
}
