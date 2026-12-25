///|
/// Only public device context may cross the maintenance login reset.
pub fn console_keys() -> Array[String] {
  [
    "OPENLEPUS_ROLE", "OPENLEPUS_SERVICES", "OPENLEPUS_LAN", "OPENLEPUS_WAN", "OPENLEPUS_BOOT_SESSION",
  ]
}
