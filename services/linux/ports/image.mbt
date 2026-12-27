///|
/// BPI-R3 image policy. Keep the gateway identity stable across member
/// reordering. Unassigned jacks stay out of both roles.
let image : Assignment = {
  uplink: Wan,
  members: [Lan1, Lan2, Lan3, Lan4],
  gateway: Lan1,
  bridge: "br-lan",
}
