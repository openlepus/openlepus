///|
fn main {
  let window = @js.global_this()
  window["uploadInFlight"] = @js.from_fn0(() => {
    let progress = window["document"]._call("getElementById", [
      @js.any("upload-progress"),
    ])
    let fraction : Double = progress["value"].cast()
    fraction > 0.0 && fraction < 1.0
  })
}
