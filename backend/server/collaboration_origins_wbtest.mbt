///|
test "direct backend keeps the configured WebSocket origin exact" {
  assert_eq(collaboration_origins("http://127.0.0.1:4500", 4500U, false), [
    "http://127.0.0.1:4500",
  ])
  assert_eq(collaboration_origins("http://localhost:4500", 4500U, false), [
    "http://localhost:4500",
  ])
}

///|
test "local preview accepts only both loopback names on its actual port" {
  for origin in ["http://127.0.0.1:4600", "http://localhost:4600"] {
    let origins = collaboration_origins(origin, 4600U, true)
    assert_eq(origins, ["http://127.0.0.1:4600", "http://localhost:4600"])
    for
      rejected in [
        "http://localhost:4500", "https://localhost:4600", "http://localhost.evil:4600",
        "http://127.0.0.2:4600", "http://[::1]:4600", "null", "",
      ] {
      assert_false(origins.contains(rejected))
    }
  }
}

///|
test "preview does not broaden a public or different-port configured origin" {
  for
    origin in [
      "https://ourdocs.example", "http://127.0.0.1:4601", "https://localhost:4600",
    ] {
    assert_eq(collaboration_origins(origin, 4600U, true), [origin])
  }
}
