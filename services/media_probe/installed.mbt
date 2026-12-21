///|
pub(all) suberror AccessError {
  Denied
}

///|
/// Only the installed virt profile owns the fixed whole-disk node. Never
/// interpret a standalone settings disk or TF partition as installation media.
/// This sample cannot authorize writes or certify an empty disk.
pub async fn installed() -> @rescue.Media {
  guard @roles.installed_virt() else { return Unavailable }
  @async.with_timeout(2000, () => {
    let path = "/dev/vda"
    guard @fs.kind(path, follow_symlink=false) is BlockDevice else {
      return Unavailable
    }
    let disk = @fs.open(path, mode=ReadOnly)
    defer disk.close()
    guard disk.kind() is BlockDevice else { return Unavailable }
    sample(disk)
  }) catch {
    err if @async.is_being_cancelled() => raise err
    @os_error.OsError(NotFound, ..) => Missing
    @os_error.OsError(AccessDenied, ..) => raise Denied
    _ => Unreadable
  }
}

///|
async fn sample(disk : @fs.File) -> @rescue.Media {
  classify(Installed(disk), interactive=true, full=false)
}
