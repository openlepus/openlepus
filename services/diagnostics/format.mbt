///|
/// Render one terminal table row consistently. Untrusted cell contents cannot
/// introduce extra columns, lines or terminal escape sequences.
fn table_row(cells : Array[String]) -> String {
  cells
  .map(cell => {
    String::from_iter(
      cell.iter().map(c => if c < ' ' || c == '\u007f' { '?' } else { c }),
    )
  })
  .join("\t")
}

///|
fn optional_cell(value : String?) -> String {
  value.unwrap_or("-")
}
