///|
pub fn accepts_gzip(value : String) -> Bool {
  let mut wildcard = false
  for token in value.split(",") {
    let parts = token.split(";").collect()
    if parts.is_empty() {
      continue
    }
    let name = parts[0].trim().to_owned().to_lower()
    let enabled = if parts.length() == 1 {
      true
    } else {
      let q = parts[1].trim().to_owned().to_lower()
      parts.length() == 2 &&
      q.has_prefix("q=") &&
      (
        q == "q=1" ||
        q == "q=1.0" ||
        q == "q=1.00" ||
        q == "q=1.000" ||
        (
          q.has_prefix("q=0.") &&
          q.length() <= 7 &&
          q[4:].iter().all(c => c >= '0' && c <= '9') &&
          q[4:].iter().any(c => c != '0')
        )
      )
    }
    if name == "gzip" {
      return enabled
    }
    if name == "*" {
      wildcard = enabled
    }
  }
  wildcard
}
