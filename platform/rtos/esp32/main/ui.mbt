///|
extern "wasm" fn paint(state : Int32, connection : Int32, busy : Int32) = "ui" "paint"

///|
extern "wasm" fn post(op : Int32) = "ui" "post"

///|
priv struct Model {
  mut relay : Int32
  mut online : Int32
  mut pending : Int32
}

///|
let view : Model = { relay: 0, online: 0, pending: 0, }

///|
pub fn observe(state : Int32, ack : Int32) -> Unit {
  if ack == 1 {
    view.pending = 0
  }
  if state < 0 {
    view.online = 0
  } else {
    view.online = 1
    view.relay = state
  }
  paint(view.relay, view.online, view.pending)
}

///|
pub fn command(cycle : Int32) -> Unit {
  if view.online == 1 && view.pending == 0 {
    view.pending = 1
    paint(view.relay, 1, 1)
    post(if cycle == 1 { 2 } else if view.relay == 1 { 0 } else { 1 })
  }
}
