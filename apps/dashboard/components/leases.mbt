///|
/// Adapters supply localized readings. Never interpret DHCP names as markup.
pub fn lease_rows(
  count : Int32,
  row : (Int32) -> (String, String, String, String),
) -> Unit {
  // Keep the small plug bundle independent of the full element dispatcher.
  let list = @ui.LEASE_LIST_ID
  @browser.trim_rows(list, count)
  for i in 0..<count {
    let (name, address, mac, remaining) = row(i)
    @browser.write_row(list, @ui.LEASE_ROW_ID, i, [
      name, address, mac, remaining,
    ])
  }
}
