///|
/// Run offline in a private staging directory before packing the state volume.
/// Refuse to replace any existing identity, even a factory marker.
async fn main {
  guard @env.args() is [_, dir] else {
    fail("expected a new TF seed directory")
  }
  @fs.mkdir(dir, permission=0o700)
  @fs.write_text(
    dir + "/identity",
    "OpenLepus TF fresh v1\n",
    permission=0o600,
    create_mode=CreateNew,
  )
  let id = @identity.load_local(dir, mdns=true)
  println(id.certificate)
}
