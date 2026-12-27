///|
/// Read the two flat, moon fmt formatted enums. Keep the patterns for
/// domain-specific payloads outside the generated region.
async fn main {
  let path = "libs/model/ui/elements.mbt"
  let source = @fs.read_text(path)
  let ports = cases(@fs.read_text("libs/model/ui/dashboard.mbt"), "Port")
  let probes = cases(source, "ProbeAction")
  let lines = []
  let arms : Array[String] = []
  let mut reading = false
  let mut firmware = false
  let mut skipping = false
  let mut sections = 0
  for raw in source.split("\n") {
    let line = raw.to_owned()
    let entry = line.trim().to_owned()
    if entry == "// End bindings" {
      skipping = false
    }
    if skipping {
      continue
    }
    lines.push(line)
    if entry == "// Generated bindings" {
      guard !arms.is_empty() else { fail("Missing binding declarations") }
      lines.append(arms)
      arms.clear()
      skipping = true
      sections += 1
    } else if line == "pub(all) enum Element {" ||
      line == "pub(all) enum FirmwareElement {" {
      firmware = line.contains("Firmware")
      reading = true
    } else if line == "}" {
      reading = false
    } else if reading && entry != "" && !entry.has_prefix("//") {
      let symbol = entry.split("(").head().unwrap().to_owned()
      let id = @compiler.binding_name(symbol)
      fn arm(pattern : String, value : String) -> Unit {
        arms.push("    " + pattern + " => \"" + value + "\"")
      }
      match entry {
        "Link(Port)" | "Ip(Port)" | "Flow(Port)" =>
          for port in ports {
            arm(
              symbol + "(" + port + ")",
              @compiler.binding_name(port) + "-" + id,
            )
          }
        "Probe(ProbeAction)" =>
          for action in probes {
            arm(
              "Probe(" + action + ")",
              id + "-" + @compiler.binding_name(action),
            )
          }
        "ReservationMac(Int32)"
        | "ReservationIp(Int32)"
        | "RemoveReservation(Int32)" => arm(symbol + "(i)", id + "-\\{i}")
        "Activity" if !firmware => arm(symbol, "device-activity")
        _ if !entry.contains("(") => arm(symbol, id)
        _ => ()
      }
    }
  }
  guard sections == 2 && !skipping else { fail("Invalid binding markers") }
  let result = lines.join("\n")
  if result != source {
    @fs.write_text(path, result)
  }
}

///|
fn cases(source : String, name : String) -> Array[String] raise {
  let values = []
  let mut inside = false
  for raw in source.split("\n") {
    let line = raw.trim().to_owned()
    if inside {
      if line == "}" {
        return values
      }
      if line != "" && !line.has_prefix("//") {
        values.push(line)
      }
    } else if line == "pub(all) enum " + name + " {" {
      inside = true
    }
  }
  fail("Missing binding enum: " + name)
}
