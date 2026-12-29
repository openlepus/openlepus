///|
/// A collapsed panel can have a valid total without a list of leases.
pub(all) enum LeaseTable {
  Loaded(Int32, (Int32) -> (String, String, String, String))
  SummaryOnly(Int32)
  Unavailable(Int32?)
}

///|
fn LeaseTable::summary(
  self : LeaseTable,
  capacity : Int32?,
  empty : String,
  unavailable : String,
) -> (String, String, Int32) {
  let (count, message, rows) = match self {
    Loaded(n, _) => (Some(n), if n == 0 { empty } else { "" }, n)
    SummaryOnly(n) => (Some(n), "—", 0)
    Unavailable(n) => (n, unavailable, 0)
  }
  let label = match (count, capacity) {
    (None, _) => "—"
    (Some(n), None) => n.to_string()
    (Some(n), Some(limit)) => "\{n} / \{limit}"
  }
  (label, message, rows)
}

///|
/// Adapters supply localized readings. Never interpret DHCP names as markup.
pub fn lease_table(
  state : LeaseTable,
  capacity? : Int32,
  empty~ : String,
  unavailable~ : String,
) -> Unit {
  let (label, message, count) = state.summary(capacity, empty, unavailable)
  @browser.set_text("lease-count", label)
  @browser.set_text("lease-empty", message)
  // Keep the small plug bundle independent of the full element dispatcher.
  let list = @ui.LEASE_LIST_ID
  @browser.trim_rows(list, count)
  guard state is Loaded(_, row) else { return }
  for i in 0..<count {
    let (name, address, mac, remaining) = row(i)
    @browser.write_row(list, @ui.LEASE_ROW_ID, i, [
      name, address, mac, remaining,
    ])
  }
}
