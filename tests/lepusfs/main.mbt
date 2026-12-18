///|
extern "C" fn getpid() -> Int32 = "getpid"

///|
extern "C" fn reboot(command : Int32) -> Int32 = "reboot"

///|
/// Only the disposable root image starts this program as PID 1.
async fn main {
  guard getpid() == 1 && @env.args() is ["/sbin/init"] else {
    fail("expected guest init")
  }
  println(@fs.read_text("/message").trim())
  ignore(reboot(0x4321fedc)) // Linux RB_POWER_OFF
}
