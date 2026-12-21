///|
pub using @processes {
  type ProcessReading,
  type ProcessObservation,
  parse_process,
  collect_processes,
  process_role,
}

///|
async fn proc_text(path : String, limit~ : Int32 = 16384) -> String {
  @processes.read_text(path, limit~)
}

///|
async fn processes() -> Unit {
  let observations = collect_processes()
  println(table_row(["PID", "PPID", "RSS_KiB", "STATE", "NAME", "ROLE"]))
  for observation in observations {
    let p = observation.process
    let memory = optional_cell(p.rss_kib.map(n => n.to_string()))
    let role = optional_cell(observation.role)
    println(table_row([p.pid, p.parent, memory, p.state, p.name, role]))
  }
}
