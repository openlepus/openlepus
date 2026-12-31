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
  let layout = @profile.Layout::read()
  let pair = layout.map(value => {
    (launch(value.spec(Network)), launch(value.spec(Manager)))
  })
  if layout is Some(NativeDhcp) {
    @init.run_roles(pair, workers=native_workers())
  } else if layout is Some(profile) && profile.direct_workers() {
    @init.run_roles(pair, workers=workers(profile))
  } else {
    @init.run_roles(pair)
  }
}
