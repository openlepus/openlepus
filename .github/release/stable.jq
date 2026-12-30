# Replace literal identifiers in the reviewed instructions before appending history.
split($rc) | join($dest) | split($old) | join($new) |
# RC1 precedes the stable notes convention. Preserve its experimental limits
# without claiming an attended hardware result from a metadata promotion.
if $rc == "v0.0.1-rc.1" then
  split("is the first public candidate for two hardware trials.") |
  join("offers two hardware trials.") |
  split("Radio, relay and restoration on this build still need an attended trial.") |
  join("Check radio, relay and restoration on an attended, unloaded plug.")
elif $rc == "v0.0.1-rc.3" then
  split("The release manifest identifies the exact candidate.") |
  join("The release manifest identifies the exact build.") |
  split("Repeat hardware qualification on the published downloads before stable sign-off.") |
  join("The [release hardware checks](https://github.com/openlepus/openlepus/issues/379) covered installation on all three card sizes, interrupted installation and repair, and short plug sessions with restoration. Extended plug operation and cold restart were tested only on an earlier build.")
else . end
