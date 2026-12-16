///|
/// A nonzero result stops the EFI runtime before it can report success.
#export_name("openlepus_main")
pub fn run() -> Int32 {
  offline_dns()
}
