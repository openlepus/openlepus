# Read diagnostic lines only. Never render raw failures or guest arguments.
def category:
  if test("QueueAlreadyClosed|guest serial EOF") then "serial EOF"
  elif contains("missing serial output:") then "serial timeout"
  elif contains("malformed UTF-8 input") then "malformed UTF-8"
  elif test("TimeoutError|timed out|deadline exceeded"; "i") then "timeout"
  elif contains("FAILED: udhcpc:") then "DHCP client"
  elif contains("FAILED:") then "assertion"
  elif contains("failed:") then "test error"
  else "other" end;
def source:
  [capture("(?: test |Failure: )(?<path>[a-zA-Z0-9_/-]+\\.mbtx?):[0-9]+").path][0] // "unknown";
[inputs | select(test(" test .*\\.mbt:[0-9]+ .* failed: |Failure: .*\\.mbtx:.* FAILED: |Failure: .*missing serial output: "))
 | {file:source, kind:category}] | unique
| map(select(.file!="e2e/main.mbt" or .kind!="assertion"))
| if length == 0 then [{file:"unknown",kind:"unclassified"}]
  else . end
