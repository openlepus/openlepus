///|
fn write_table(id : String, rows : Array[Array[String]]) -> Unit {
  @browser.by_id(id).table(rows)
}

///|
fn label_table(id : String, label : String, columns : String) -> Unit {
  @browser.by_id(id).table_labels(
    label,
    columns.split("\t").map(x => x.to_owned()).to_array(),
  )
}

///|
fn family_label(family : Int32) -> String {
  match family {
    2 => "IPv4"
    10 => "IPv6"
    _ => family.to_string()
  }
}

///|
fn network_cells(row : @model.NetworkRow) -> Array[String] {
  match row {
    Link(index~, name~, mtu~, flags~, mac~) =>
      [
        index.to_string(),
        name.unwrap_or("—"),
        mtu.map(n => n.to_string()).unwrap_or("—"),
        flags.to_string(),
        mac.unwrap_or("—"),
      ]
    Address(index~, family~, address~, prefix~, scope~) =>
      [
        index.to_string(),
        family_label(family),
        address.unwrap_or("—") + "/" + prefix.to_string(),
        scope.to_string(),
      ]
    Route(family~, destination~, prefix~, gateway~, output~, table~, kind~) =>
      [
        table.to_string(),
        family_label(family),
        destination.unwrap_or("—") + "/" + prefix.to_string(),
        gateway.unwrap_or("—"),
        output.map(n => n.to_string()).unwrap_or("—"),
        kind.to_string(),
      ]
    Neighbor(family~, address~, index~, mac~, state~) =>
      [
        index.to_string(),
        family_label(family),
        address.unwrap_or("—"),
        mac.unwrap_or("—"),
        state.to_string(),
      ]
  }
}

///|
let table_sample : Ref[@model.NetworkTableSnapshot?] = Ref(None)

///|
let table_offset : Ref[Int32] = Ref(0)

///|
const TABLE_PAGE = 32

///|
fn show_network_table(start : Int32) -> Unit {
  guard table_sample.val is Some(sample) else { return }
  let total = sample.rows.length()
  let table = sample.table
  guard total > 0 else {
    localized(TableStatus, () => {
      tr(TableButton(table)) + " · " + tr(TableEmpty)
    })
    return
  }
  guard start >= 0 && start < total else { return }
  table_offset.val = start
  let end = (start + TABLE_PAGE).min(total)
  let cells = sample.rows[start:end].to_owned().map(network_cells)
  write_table(@ui.Element::TableRows.id(), cells)
  translate_table()
  let range = (start + 1).to_string() +
    "–" +
    end.to_string() +
    " / " +
    total.to_string()
  localized(TableStatus, () => {
    tr(TableButton(table)) + " · " + tr(TableSnapshot) + " · " + range
  })
  disabled(TablePrevious, start == 0)
  disabled(TableNext, end == total)
}

///|
fn translate_table() -> Unit {
  guard table_sample.val is Some(sample) && !sample.rows.is_empty() else {
    return
  }
  label_table(
    @ui.Element::TableRows.id(),
    tr(TableButton(sample.table)),
    tr(TableColumns(sample.table)),
  )
}

///|
fn read_network_table(table : @model.NetworkTable) -> Unit {
  table_sample.val = None
  text(TableRows, "")
  disabled(TableNext, true)
  disabled(TablePrevious, true)
  for kind in @model.NetworkTable::all() {
    disabled(TableButton(kind), true)
  }
  localized(TableStatus, () => {
    tr(TableButton(table)) + " · " + tr(TableLoading)
  })
  match table {
    Links => diagnostic_read(table.path(), body => table_reply(Links, body))
    Addresses =>
      diagnostic_read(table.path(), body => table_reply(Addresses, body))
    Routes => diagnostic_read(table.path(), body => table_reply(Routes, body))
    Neighbors =>
      diagnostic_read(table.path(), body => table_reply(Neighbors, body))
  }
}

///|
fn table_reply(table : @model.NetworkTable, body : String) -> Unit {
  for kind in @model.NetworkTable::all() {
    disabled(TableButton(kind), false)
  }
  table_sample.val = Some(@model.NetworkTableSnapshot::decode(table, body)) catch {
    _ => {
      localized(TableStatus, () => {
        tr(TableButton(table)) + " · " + tr(TableUnavailable)
      })
      None
    }
  }
  show_network_table(0)
}

///|
fn bind_network_tables() -> Unit {
  on_click(TableButton(Links), () => read_network_table(Links))
  on_click(TableButton(Addresses), () => read_network_table(Addresses))
  on_click(TableButton(Routes), () => read_network_table(Routes))
  on_click(TableButton(Neighbors), () => read_network_table(Neighbors))
  on_click(TablePrevious, () => {
    show_network_table(table_offset.val - TABLE_PAGE)
  })
  on_click(TableNext, () => show_network_table(table_offset.val + TABLE_PAGE))
}
