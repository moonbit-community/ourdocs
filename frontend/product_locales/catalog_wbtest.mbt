///|
fn placeholders(template : String) -> Array[String] {
  let names : Array[String] = []
  for part in template.split("{").drop(1) {
    if part.split("}").next() is Some(name) {
      names.push(name.to_owned())
    }
  }
  names.sort()
  names
}

///|
test "product catalog retains complete product messages" {
  let catalog = catalog()
  assert_eq(catalog.text("en", "auth.submit"), "Sign in")
  assert_eq(catalog.text("zh", "auth.submit"), "登录")
  assert_eq(
    catalog.text("en", "reader.updated", params={ "date": "Monday" }),
    "Updated Monday",
  )
}

///|
test "product locales have matching keys and placeholders" {
  for key, english in en_messages {
    if !key.has_suffix(".one") {
      let translated = zh_messages.get(key).unwrap()
      assert_false(translated.is_empty())
      assert_eq(placeholders(translated), placeholders(english))
    }
  }
}
