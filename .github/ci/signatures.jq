# Read diagnostic lines only. Never render raw failures or guest arguments.
def category:
  if contains("wr failed TimeoutError") then "Rescue peer timeout"
  elif contains("probe grew the file") then "firmware probe size"
  elif test("QueueAlreadyClosed|guest serial EOF") then "serial EOF"
  elif contains("missing serial output:") then "serial timeout"
  elif contains("malformed UTF-8 input") then "malformed UTF-8"
  elif test("TimeoutError|timed out|deadline exceeded"; "i") then "timeout"
  elif contains("FAILED: udhcpc:") then "DHCP client"
  elif contains("FAILED:") then "assertion"
  elif contains("failed:") then "test error"
  else "other" end;
def source:
  [capture("(?: test |Failure: )(?<path>[a-zA-Z0-9_/-]+\\.mbtx?):[0-9]+").path][0] // "unknown";
[inputs |
 if contains("net::ERR_CERT_VERIFIER_CHANGED") then
   {file:"browser",kind:"certificate verifier changed"}
 elif test("TimeoutError: page\\.(reload|waitForURL|goto):") then
   {file:"browser",kind:"navigation timeout"}
 elif test(" test .*\\.mbt:[0-9]+ .* failed: |Failure: .*\\.mbtx:.* FAILED: |Failure: .*missing serial output: ") then
   {file:source, kind:category}
 else empty end] | unique
| map(select(.file!="e2e/main.mbt" or .kind!="assertion"))
| if length == 0 then [{file:"unknown",kind:"unclassified"}]
  else . end
