///|
/// Translate standalone command arguments into the existing typed diagnostic
/// API. The dispatcher checks callback markers before invoking this adapter.
async fn invoke(name : String, args : Array[String]) -> Int32 {
  let request = ["lepus", name, ..args]
  guard select(request, _ => None) is Some(command) else { return 2 }
  execute(command)
}

///|
/// The serial and diagnostic profiles retain the original prefixed syntax.
/// Preserve exit 64 for an unrecognized legacy invocation.
pub async fn dispatch_legacy(
  args : Array[String],
  get : (String) -> String?,
) -> Int32? {
  guard args is ["/sbin/lepus" | "lepus", ..] &&
    select(args, get) is Some(command) else {
    return None
  }
  Some(execute(command))
}

///|
async fn execute(command : Diagnostic) -> Int32 {
  run(command) catch {
    err if @async.is_being_cancelled() => raise err
    MediaFailure(code) => {
      println("Installation media (read-only sample): " + code)
      return 1
    }
    @media_probe.Denied => {
      println("Installation media access denied")
      return 1
    }
    NoReply(target) => {
      println("No reply from \{target}")
      return 1
    }
    err => {
      println("Diagnostic unavailable: \{err}")
      return 1
    }
  }
  0
}

///|
#custom.command(name="help", dir="bin", kind="command", summary="Show diagnostic help", profiles=["development", "maintenance"], shell=true)
pub async fn help_command(args : Array[String]) -> Int32 {
  invoke("help", args)
}

///|
#custom.command(name="status", dir="bin", kind="command", summary="Show system status or sample installation media with status media", profiles=["development", "maintenance"], shell=true)
pub async fn status_command(args : Array[String]) -> Int32 {
  invoke("status", args)
}

///|
#custom.command(name="uptime", dir="bin", kind="command", summary="Show system uptime", profiles=["development", "maintenance"], shell=true)
pub async fn uptime_command(args : Array[String]) -> Int32 {
  invoke("uptime", args)
}

///|
#custom.command(name="free", dir="bin", kind="command", summary="Show memory availability", profiles=["development", "maintenance"], shell=true)
pub async fn free_command(args : Array[String]) -> Int32 {
  invoke("free", args)
}

///|
#custom.command(name="ps", dir="bin", kind="command", summary="List observed processes", profiles=["development", "maintenance"], shell=true)
pub async fn ps_command(args : Array[String]) -> Int32 {
  invoke("ps", args)
}

///|
#custom.command(name="version", dir="bin", kind="command", summary="Show the development version", profiles=["development", "maintenance"], shell=true)
pub async fn version_command(args : Array[String]) -> Int32 {
  invoke("version", args)
}

///|
#custom.command(name="dmesg", dir="bin", kind="command", summary="Show kernel messages", profiles=["development", "maintenance"], shell=true)
pub async fn dmesg_command(args : Array[String]) -> Int32 {
  invoke("dmesg", args)
}

///|
#custom.command(name="df", dir="bin", kind="command", summary="Show filesystem capacity", profiles=["development", "maintenance"], shell=true)
pub async fn df_command(args : Array[String]) -> Int32 {
  invoke("df", args)
}

///|
#custom.command(name="ls", dir="bin", kind="command", summary="List allowed diagnostic files", profiles=["development", "maintenance"], shell=true)
pub async fn ls_command(args : Array[String]) -> Int32 {
  invoke("ls", args)
}

///|
#custom.command(name="cat", dir="bin", kind="command", summary="Read an allowed diagnostic file", profiles=["development", "maintenance"], shell=true)
pub async fn cat_command(args : Array[String]) -> Int32 {
  invoke("cat", args)
}

///|
#custom.command(name="tail", dir="bin", kind="command", summary="Read the end of an allowed diagnostic file", profiles=["development", "maintenance"], shell=true)
pub async fn tail_command(args : Array[String]) -> Int32 {
  invoke("tail", args)
}

///|
#custom.command(name="service", dir="sbin", kind="command", summary="Show service status or restart manager, network, httpd, ntpd, lan-dnsd or lan-dhcpd", profiles=["development", "maintenance"], shell=true)
pub async fn service_command(args : Array[String]) -> Int32 {
  if args is ["restart", name] {
    guard @env.get_env_var("OPENLEPUS_WAN_CLIENT_ID") is None &&
      @env.get_env_var("OPENLEPUS_WAN_INTERFACE") is None else {
      return 64
    }
    let target : @service.RestartTarget = match name {
      "manager" => Manager
      "network" => Network
      "httpd" => Https
      "ntpd" => Ntp
      "lan-dhcpd" => LanDhcp
      "lan-dnsd" => LanDns
      _ => {
        println("Unknown or unsupported service scope")
        return 2
      }
    }
    let outcome = @restart.restart(target) catch {
      err if @async.is_being_cancelled() => raise err
      _ => @restart.ClientResult::Unknown
    }
    match outcome {
      Result(Finished(RestartSucceeded)) => {
        println("Restarted \{name}")
        return 0
      }
      Result(answer) => println("Restart \{name}: \{answer.wire()}")
      NoOwner => println("Restart \{name}: owner unavailable")
      Unknown => println("Restart \{name}: outcome unknown")
    }
    return 1
  }
  invoke("service", args)
}

///|
#custom.command(name="logs", dir="bin", kind="command", summary="Show service journals", profiles=["development", "maintenance"], shell=true)
pub async fn logs_command(args : Array[String]) -> Int32 {
  invoke("logs", args)
}

///|
#custom.command(name="ss", dir="bin", kind="command", summary="Show listening sockets", profiles=["development", "maintenance"], shell=true)
pub async fn ss_command(args : Array[String]) -> Int32 {
  invoke("ss", args)
}

///|
#custom.command(name="ip", dir="bin", kind="command", summary="Show network observations", profiles=["development", "maintenance"], shell=true)
pub async fn ip_command(args : Array[String]) -> Int32 {
  invoke("ip", args)
}

///|
#custom.command(name="ping", dir="bin", kind="command", summary="Probe an IPv4 address", profiles=["development", "maintenance"], shell=true)
pub async fn ping_command(args : Array[String]) -> Int32 {
  invoke("ping", args)
}

///|
#custom.command(name="nslookup", dir="bin", kind="command", summary="Look up a DNS name", profiles=["development", "maintenance"], shell=true)
pub async fn nslookup_command(args : Array[String]) -> Int32 {
  invoke("nslookup", args)
}
