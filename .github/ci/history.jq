def duration: (.updatedAt | fromdateiso8601) - (.createdAt | fromdateiso8601);
def p50:
  map(duration) | sort | length as $n |
  if $n == 0 then "n/a" else ((.[($n/2|floor)] + .[(($n-1)/2|floor)]) / 2 | tostring) end;
(if $source == "main" then "## Main push history" else "## Pull request history" end),
"Latest completed runs (up to 60). Durations include runner queueing. Medians use successful runs only.",
"",
"| Workflow | Passed | Failed | Other | Latest 10 median (s) | Previous 10 median (s) |",
"|---|---:|---:|---:|---:|---:|",
(group_by(.workflowName)[] |
 map(select(.conclusion=="success")) as $ok |
 map(select(.conclusion=="failure" or .conclusion=="timed_out")) as $bad |
 "| \(.[0].workflowName) | \($ok|length) | \($bad|length) | \(length-($ok|length)-($bad|length)) | \($ok[:10]|p50) | \($ok[10:20]|p50) |"),
"",
"### Failure signatures across all attempts",
"Includes failures that passed on rerun. Found \($failures | unique_by([.run,.job]) | length) failed job or workflow records. Counts below are distinct runs per signature.",
"",
"| Job | Source | Symptom | Runs | Latest |",
"|---|---|---|---:|---|",
($failures | group_by([.job,.file,.kind]) | map(unique_by(.run) | sort_by(.run) | reverse) | sort_by(length,.[0].run) | reverse | .[] |
 "| \(.[0].job) | \(.[0].file) | \(.[0].kind) | \(length) | [\(.[0].run)](\(.[0].url)) |"),
(if ($failures|length)==0 then "No failed runs in this window." else empty end)
