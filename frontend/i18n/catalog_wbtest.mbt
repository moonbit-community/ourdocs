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
test "registered locales provide matching keys and named placeholders" {
  let ids : Set[String] = Set([])
  for entry in locales {
    assert_false(ids.contains(entry.id))
    ids.insert(entry.id)
    assert_false(entry.tag.is_empty())
    assert_false(entry.label.is_empty())
    for key, english in en_messages {
      if !key.has_suffix(".one") {
        let translated = entry.messages.get(key).unwrap()
        assert_false(translated.is_empty())
        assert_eq(placeholders(translated), placeholders(english))
      }
    }
    for key, translated in entry.messages {
      let segments = key.split(".").to_array()
      let category = segments[segments.length() - 1]
      let plural = ["zero", "one", "two", "few", "many", "other"].contains(
        category.to_owned(),
      )
      let reference = if plural {
        key[0:key.length() - category.length()].to_owned() + "other"
      } else {
        key
      }
      assert_eq(
        placeholders(translated),
        placeholders(en_messages.get(reference).unwrap()),
      )
    }
  }
}

///|
test "locale normalization and missing messages fall back predictably" {
  assert_eq(locale("zh-CN").id, "zh")
  assert_eq(locale("unsupported").id, "en")
  assert_eq(text("unsupported", "auth.submit"), "Sign in")
  assert_eq(lookup({}, "auth.submit"), "Sign in")
  assert_eq(text("en", "unknown.key"), "unknown.key")
}

///|
test "named interpolation preserves values and uses locale plural rules" {
  assert_eq(text("en", "documents.count", count=0), "0 documents")
  assert_eq(text("en", "documents.count", count=1), "1 document")
  assert_eq(text("en", "documents.count", count=2), "2 documents")
  assert_eq(text("zh", "documents.count", count=1), "1 篇文档")
  let params : Map[String, String] = { "date": "{count} — 🚀" }
  assert_eq(text("en", "reader.updated", params~), "Updated {count} — 🚀")
  assert_eq(
    text("zh", "reader.updated", params={ "date": "2026年10月28日" }),
    "更新于 2026年10月28日",
  )
  assert_eq(params.length(), 1)
  assert_eq(interpolate("{missing}", {}), "{missing}")
}

///|
test "new locales can add plural categories without modifying views" {
  let russian : Locale = {
    id: "ru",
    tag: "ru",
    label: "Russian",
    messages: {
      "documents.count.one": "one:{count}",
      "documents.count.few": "few:{count}",
      "documents.count.many": "many:{count}",
      "documents.count.other": "other:{count}",
    },
  }
  assert_eq(translate(russian, "documents.count", count=1), "one:1")
  assert_eq(translate(russian, "documents.count", count=2), "few:2")
  assert_eq(translate(russian, "documents.count", count=5), "many:5")
  let incomplete : Locale = {
    id: "fr",
    tag: "fr",
    label: "French",
    messages: {},
  }
  assert_eq(translate(incomplete, "auth.submit"), "Sign in")
  assert_eq(translate(incomplete, "documents.count", count=0), "0 documents")
  assert_eq(translate(incomplete, "documents.count", count=1), "1 document")
}

///|
test "interpolation preserves complete Unicode literal spans" {
  assert_eq(interpolate("💡 Tips 😀", {}), "💡 Tips 😀")
  assert_eq(
    interpolate("💡{tip}😀 {missing} 🚀{tip}💡", {
      "tip": "提示 {raw}",
    }),
    "💡提示 {raw}😀 {missing} 🚀提示 {raw}💡",
  )
  assert_eq(
    interpolate("é 👩‍💻 {tip}", { "tip": "中文" }),
    "é 👩‍💻 中文",
  )
}
