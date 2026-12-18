///|
async test "the LAN and radio locks exclude only a second writer on the same network" {
  let root = @fs.tmpdir(prefix="dhcp-lock")
  defer @fs.remove(root, recursive=true)
  let path = root + "/" + lan.service + ".lock"
  let owner = claim(path)
  let independent = claim(root + "/" + radio.service + ".lock")
  defer independent.close()
  @runtime.replace(root + "/leases", "")
  assert_true(
    try {
      let other = claim(path)
      other.close()
      false
    } catch {
      Failure(message) => message.contains("LAN DHCP already owned")
      _ => false
    },
  )
  owner.close()
  let next = claim(path)
  next.close()
}
