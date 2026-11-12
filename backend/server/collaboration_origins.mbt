///|
/// The preview runner opts into the two exact loopback origins on its port.
/// A configured public origin remains exact even when launched by the runner.
fn collaboration_origins(
  origin : String,
  port : UInt32,
  preview : Bool,
) -> Array[String] {
  let loopback = "http://127.0.0.1:\{port}"
  let localhost = "http://localhost:\{port}"
  if preview && (origin == loopback || origin == localhost) {
    [loopback, localhost]
  } else {
    [origin]
  }
}
