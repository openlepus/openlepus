///|
fn display_dns(h : Snapshot, serve~ : Bool) -> Unit {
  let conflict = h.number("mdns") == 3.0
  @widgets.dns_warning(
    "details:has(#mdns) > summary",
    primary=if conflict {
      Some(t("mDNS name conflict", "mDNS 名称冲突"))
    } else {
      None
    },
  )
  @browser.set_text(
    "mdns",
    if h.number("mdns") == 2.0 {
      h.label("mdns_name") + " · " + t("Published", "已发布")
    } else if h.number("mdns") == 1.0 {
      t("Probing", "探测中")
    } else if conflict {
      t("Name conflict", "名称冲突")
    } else {
      t("Off", "已关闭")
    },
  )

  if serve {
    @browser.set_text("record", "openlepus.plug → 192.0.2.1")
    @browser.set_text(
      "answers",
      @widgets.DnsCounter::Count(h.number("answers").to_string()).text(
        format=@browser.format_count,
        missing="—",
      ),
    )
  }
}
