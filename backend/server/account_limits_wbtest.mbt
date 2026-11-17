///|
test "account limits separate trusted proxy clients without trusting prefix addresses" {
  assert_eq(account_proxy_ip("127.0.0.1", "198.51.100.1", true), "198.51.100.1")
  assert_eq(account_proxy_ip("127.0.0.1", "198.51.100.2", true), "198.51.100.2")
  assert_eq(
    account_proxy_ip("127.0.0.1", "forged, 198.51.100.2", true),
    "198.51.100.2",
  )
  assert_eq(account_proxy_ip("::1", "2001:DB8::1", true), "2001:db8::1")
  assert_eq(account_proxy_ip("127.0.0.1", "198.51.100.1", false), "127.0.0.1")
  assert_eq(
    account_proxy_ip("198.51.100.9", "198.51.100.1", true),
    "198.51.100.9",
  )
  for value in ["", "forged", "198.51.100.1, ", "1".repeat(46)] {
    assert_eq(account_proxy_ip("127.0.0.1", value, true), "127.0.0.1")
  }
}
