///|
extern "C" fn fixture_size() -> Int32 = "fixture_size"

///|
extern "C" fn fixture_action() -> Int32 = "fixture_action"

///|
extern "C" fn report(result : Int32) -> Unit = "fixture_report"

///|
#export_name("openlepus_main")
pub fn run() -> Int32 {
  report(@installer.apply(fixture_size(), fixture_action()))
  0
}
