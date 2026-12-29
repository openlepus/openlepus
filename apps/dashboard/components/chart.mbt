///|
/// Shared 1000 × 200 plot. A gap starts a new stroke and closes the previous fill.
pub fn trace(
  count : Int32,
  position : (Int32) -> Double,
  value : (Int32) -> Double,
  scale : Double,
  gap~ : (Int32) -> Bool = _ => false,
) -> (String, String) {
  let line = StringBuilder()
  let area = StringBuilder()
  let mut left = 0.0
  let height = @ui.PLOT_HEIGHT.to_double()
  for i in 0..<count {
    let x = position(i)
    let y = (height * (1.0 - value(i) / scale)).round()
    let step = if i == 0 || gap(i) {
      left = x
      // A zero-length segment with round caps marks an isolated sample.
      "M\{x} \{y}h0"
    } else {
      "L\{x} \{y}"
    }
    line.write_string(step)
    area.write_string(step)
    if i + 1 == count || gap(i + 1) {
      area.write_string("V\{@ui.PLOT_HEIGHT}H\{left}Z")
    }
  }
  (line.to_string(), area.to_string())
}
