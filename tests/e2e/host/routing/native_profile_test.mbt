///|
async test "WAN DHCP renewal, expiry and upstream DNS recovery" {
  browser("wan")
}

///|
async test "interrupted network trials recover a single owner and reject stale confirmations" {
  browser("interrupted")
}

///|
async test "service readiness separates upstream loss, silent DNS and missing processes" {
  browser("services")
}
