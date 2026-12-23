///|
async fn check(file : String) -> Json {
  guard @fs.file_size(file) <= 268435456L else {
    fail("archive exceeds audit limit")
  }
  @shared.audit(@shared.open_archive(@fs.read_binary(file)))
}

///|
async fn main {
  guard @env.args() is [_, file] else { @env.exit(2) }
  let results = check(file) catch {
    err => {
      @stdio.stderr.text.write("image audit failed: \{err}\n")
      @env.exit(2)
    }
  }
  @stdio.stdout.text.write(results.stringify(indent=2) + "\n")
  if results != Json::array([]) {
    @env.exit(1)
  }
}
