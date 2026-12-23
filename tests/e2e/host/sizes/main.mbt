///|
/// Report only payload counts. Never include file names or device contents
/// in an error from the private production archive.
async fn report(profile : String) -> String {
  let name = "device-" + profile
  let dir = @fs.tmpdir(prefix="openlepus-size-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  @lab.production(dir, name, "board-init", tf=profile == "tf-local")
  let archive = @lab.load(name + "/boot.cpio")
  if profile == "hardware" {
    ignore(@lab.identity(name, archive, []))
  }
  guard @shared.sizes(@shared.open_archive(archive)) is Object(fields) else {
    fail("no inventory")
  }
  let lines = []
  for key, value in fields {
    lines.push(key + " " + value.stringify() + "\n")
  }
  lines.sort()
  lines.join("")
}

///|
async fn main {
  guard @env.args() is [_, profile] && profile is ("hardware" | "tf-local") else {
    @env.exit(2)
  }
  let text = report(profile) catch {
    _ => {
      @stdio.stderr.text.write(
        "Production archive, dependencies or identity profile mismatch\n",
      )
      @env.exit(1)
    }
  }
  @stdio.stdout.text.write(text)
}
