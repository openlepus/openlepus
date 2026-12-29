///|
extern "js" fn row_count(h : Snapshot) -> Int32 =
  #|h => h.pool?.rows.length ?? (h.pool===null ? -1 : -2)

///|
extern "js" fn lease_at(h : Snapshot, index : Int32) -> Snapshot =
  #|(h,i) => h.pool.rows[i]

///|
extern "js" fn lease_name(row : Snapshot) -> String =
  #|r => {
  #|  if (!/^(?:[0-9a-f]{2}){1,63}$/.test(r.name_hex)) return '—'
  #|  try {
  #|    const bytes=Uint8Array.from(r.name_hex.match(/../g),x=>parseInt(x,16))
  #|    const name=new TextDecoder('utf-8',{fatal:true}).decode(bytes).trim()
  #|    return !name || /[\p{Cc}\p{Cf}]/u.test(name) ? '—' : name
  #|  } catch {return '—'}
  #|}

///|
extern "js" fn pool_info(h : Snapshot) -> Snapshot =
  #|h => h.pool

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
  let count = row_count(h)
  if count >= 0 {
    let pool = pool_info(h)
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
  let state : @widgets.LeaseTable = match count {
    -2 => SummaryOnly(h.number("leases").to_int())
    -1 => Unavailable(Some(h.number("leases").to_int()))
    n =>
      Loaded(n, i => {
        let row = lease_at(h, i)
        (
          lease_name(row),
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
