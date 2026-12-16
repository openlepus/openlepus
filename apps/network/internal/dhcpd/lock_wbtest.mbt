///|
async test "the LAN lock excludes another writer until the owner closes" {
  let root = @fs.tmpdir(prefix="dhcp-lock")
  defer @fs.remove(root, recursive=true)
  let path = root + "/dhcp.lock"
  let owner = claim(path)
  replace(root + "/leases", "")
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
