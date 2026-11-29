///|
test "image viewer fits without upscaling and clamps zoom and pan" {
  let state = {
    ..ImageViewer::empty(),
    fit: true,
    width: 2000,
    height: 1000,
    viewport_width: 800,
    viewport_height: 600,
  }.constrain()
  assert_eq(state.zoom, 0.4)
  assert_eq(state.x, 0)
  let actual = state.zoom_at(1, 0, 0)
  assert_eq(actual.zoom, 1)
  assert_eq({ ..actual, x: 900, y: -900, }.constrain().x, 600)
  assert_eq({ ..actual, x: 900, y: -900, }.constrain().y, -200)
  assert_eq(state.zoom_at(20, 0, 0).zoom, 8)
  assert_eq(state.zoom_at(0.001, 0, 0).zoom, 0.1)
  let small = { ..state, width: 300, height: 200, }.constrain()
  assert_eq(small.zoom, 1)
  assert_eq({ ..small, x: 10, y: 10, }.constrain().x, 0)
}

///|
test "image viewer zoom keeps the chosen point fixed and resize refits" {
  let state = {
    ..ImageViewer::empty(),
    fit: true,
    width: 2000,
    height: 1600,
    viewport_width: 800,
    viewport_height: 600,
  }.constrain()
  let zoomed = state.zoom_at(0.75, 100, 40)
  assert_eq(zoomed.x, -100)
  assert_eq(zoomed.y, -40)
  assert_eq((100.0 - zoomed.x) / zoomed.zoom, 100.0 / state.zoom)
  let resized = { ..state, viewport_width: 400, viewport_height: 300, }.constrain()
  assert_eq(resized.zoom, 0.1875)
  let manual = { ..zoomed, viewport_width: 400, viewport_height: 300, }.constrain()
  assert_eq(manual.zoom, zoomed.zoom)
}
