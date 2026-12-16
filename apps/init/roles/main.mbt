///|
fn launch(spec : @profile.Spec) -> @init.Launch {
  {
    executable: spec.executable,
    role: Some(spec.role.argument()),
    no_new_privs: spec.no_new_privs,
  }
}

///|
fn main {
  @init.run_roles(
    @profile.Layout::read().map(layout => {
      (launch(layout.spec(Network)), launch(layout.spec(Manager)))
    }),
  )
}
