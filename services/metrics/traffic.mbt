///|
/// A collection result before the shared feed computes the WAN delta.
pub(all) struct NetworkReading {
  state : @model.NetworkSample
  sample : @model.WanCounters?
}

///|
/// Linux prints CLOCK_BOOTTIME with two fractional digits in /proc/uptime.
/// Keep this clock separate from the wall clock and the whole-second trials.
fn boot_ms(text : String) -> UInt64 raise MetricError {
  lexmatch text.trim() {
    (re"^[0-9]+" as seconds) +
    re"\." +
    (re"[0-9]{2}" as fraction) +
    re"([ \t]+.*)?$" =>
      @string.parse_uint64("\{seconds}\{fraction}0", radix=10) catch {
        _ => raise Overflow("uptime")
      }
    _ => raise Invalid("uptime")
  }
}

///|
/// A missing clock or interface index only makes the rate unavailable.
pub async fn wan_counters(
  dev : String,
  port : @model.PortStatus,
) -> @model.WanCounters? {
  try {
    let at_ms = boot_ms(@fs.read_text("/proc/uptime"))
    let ifindex = @string.parse_int(
      @fs.read_text("/sys/class/net/" + dev + "/ifindex").trim(),
      radix=10,
    )
    port.counters(ifindex~, at_ms~)
  } catch {
    _ => None
  }
}
