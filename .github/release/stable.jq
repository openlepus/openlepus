# Replace literal identifiers in the reviewed instructions before appending history.
split($rc) | join($dest) | split($old) | join($new) |
# RC1 precedes the stable notes convention. Preserve its experimental limits
# without claiming an attended hardware result from a metadata promotion.
if $rc == "v0.0.1-rc.1" then
  split("is the first public candidate for two hardware trials.") |
  join("offers two hardware trials.") |
  split("Radio, relay and restoration on this build still need an attended trial.") |
  join("Check radio, relay and restoration on an attended, unloaded plug.")
else . end
