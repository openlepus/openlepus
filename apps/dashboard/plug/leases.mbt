///|
fn clear_pool() -> Unit {
  for key in ["pool-time", "pool-mask", "pool-dns", "pool-gateway"] {
    @browser.set_text(key, "—")
  }
}

///|
fn clear_leases() -> Unit {
  clear_pool()
  @browser.set_text("pool", "—")
  draw_leases(Unavailable(None))
}

///|
fn display_leases(h : Snapshot) -> Unit {
  let pool = h.fields.get("pool")
  let rows = match pool {
    Some({ "rows": Array(rows), .. }) => rows
    _ => []
  }
  if pool is Some(Object(fields)) {
    let pool : Snapshot = { fields, }
    @browser.set_text(
      "pool",
      pool.label("first") + " – " + pool.label("last"),
    )
    @browser.set_text("pool-time", lease_duration(pool.number("lease_s")))
    @browser.set_text("pool-mask", pool.label("mask"))
    @browser.set_text("pool-dns", pool.label("dns"))
    @browser.set_text("pool-gateway", station_value(pool, "gateway"))
  } else {
    clear_pool()
  }
  let state : @widgets.LeaseTable = match pool {
    None => SummaryOnly(h.number("leases").to_int())
    Some(Null) => Unavailable(Some(h.number("leases").to_int()))
    Some(_) =>
      Loaded(rows.length(), i => {
        let row : Snapshot = {
          fields: match rows[i] {
            Object(fields) => fields
            _ => {}
          },
        }
        (
          lease_name(row.label("name_hex")),
          row.label("ip"),
          row.label("mac"),
          t("Remaining ", "剩余 ") + lease_duration(row.number("left_s")),
        )
      })
  }
  draw_leases(state)
}

///|
fn draw_leases(state : @widgets.LeaseTable) -> Unit {
  @widgets.lease_table(
    state,
    capacity=4,
    empty=t("No active leases", "暂无有效租约"),
    unavailable=t("Lease table unavailable", "无法读取租约"),
  )
}

///|
fn lease_name(raw : String) -> String {
  guard hex_bytes(raw, 63) is Some(bytes) else { return "—" }
  let name = (@utf8.decode(bytes) catch { _ => return "—" }).trim().to_owned()
  if name.is_empty() ||
    @regexp.RegExp("[\\p{Cc}\\p{Cf}]", flags="u").test_(name) {
    "—"
  } else {
    name
  }
}
