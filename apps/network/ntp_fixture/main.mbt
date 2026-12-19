///|
extern "C" fn slew(us : Int64) -> Int32 = "openlepus_slew_microseconds"

///|
async fn main {
  guard @fs.read_text("/proc/cmdline")
    .trim()
    .split(" ")
    .any(token => token == "OPENLEPUS_NTP_TEST=1") else {
    fail("expected disposable NTP guest")
  }
  @worker.run(@env.args(), fixture_slew=us => {
    guard slew(us) == 0 else { fail("clock slew rejected") }
  })
}
