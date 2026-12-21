///|
test "allow only a complete topic selection and one optional positive history ID" {
  let selection : @model.Selection = {
    topics: [Network, Maintenance],
    watch: Some(17UL),
  }
  assert_eq(@model.Selection::decode(selection.encode()), selection)
  for
    text in [
      (
        #|{"topics":[]}
      ),
      (
        #|{"topics":["network.status","network.status"]}
      ),
      (
        #|{"topics":["network.status"],"watch":"0"}
      ),
      (
        #|{"topics":["network.status"],"watch":1}
      ),
      (
        #|{"topics":["network.status"],"type":"refresh"}
      ),
      (
        #|{"topics":["network.status"],"topics":["system.hostname"]}
      ),
      (
        #|{"topics":["system.uptime","unknown"]}
      ),
      (
        #|{"topics":[42]}
      ),
      (
        #|{"topics":"system.memory"}
      ),
    ] {
    try @model.Selection::decode(text) catch {
      _ => ()
    } noraise {
      _ => fail("accepted invalid selection")
    }
  }
}
