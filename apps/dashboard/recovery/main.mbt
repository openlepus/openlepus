///|
fn repair() -> Bool = "transfer" "repair"

///|
fn main {
  @transfer.bind(if repair() { "/repair" } else { "/install" })
}
