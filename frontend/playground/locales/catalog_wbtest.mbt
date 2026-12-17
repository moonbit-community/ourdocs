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
test "playground catalog retains demo messages" {
  let catalog = catalog()
  assert_eq(catalog.text("en", "playground.title"), "Blocks playground")
  assert_eq(catalog.text("zh", "playground.title"), "块编辑器演示")
}

///|
test "playground locales have matching keys and placeholders" {
  for key, english in demo_en_messages {
    let translated = demo_zh_messages.get(key).unwrap()
    assert_false(translated.is_empty())
    assert_eq(placeholders(translated), placeholders(english))
  }
}
