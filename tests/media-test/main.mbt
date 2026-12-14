///|
extern "C" fn fixture_size() -> Int32 = "fixture_size"

///|
extern "C" fn fixture_action() -> Int32 = "fixture_action"

///|
extern "C" fn report(result : Int32) -> Unit = "fixture_report"

///|
fn main {
  report(@installer.apply(fixture_size(), fixture_action()))
}
