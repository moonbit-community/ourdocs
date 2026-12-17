///|
test "catalog normalizes locales and falls back to English" {
  let english : Locale = { id: "en", tag: "en", label: "English", }
  let chinese : Locale = { id: "zh", tag: "zh-CN", label: "中文", }
  let catalog = Catalog::new(english, supported=[chinese])
  catalog.register("en", {
    "auth.submit": "Sign in",
    "reader.updated": "Updated {date}",
    "items.one": "{count} item",
    "items.other": "{count} items",
  })
  catalog.register("zh", {
    "auth.submit": "登录",
    "items.other": "{count} 项",
  })

  assert_eq(catalog.locale("zh-CN").id, "zh")
  assert_eq(catalog.locale("unsupported").id, "en")
  assert_eq(catalog.text("zh", "auth.submit"), "登录")
  assert_eq(
    catalog.text("zh", "reader.updated", params={ "date": "周一" }),
    "Updated 周一",
  )
  assert_eq(catalog.text("en", "items", count=0), "0 items")
  assert_eq(catalog.text("en", "items", count=1), "1 item")
  assert_eq(catalog.text("zh", "items", count=2), "2 项")
  assert_eq(catalog.text("en", "missing.message"), "missing.message")
}

///|
test "catalog merge preserves locale order and each source registration" {
  let english : Locale = { id: "en", tag: "en", label: "English", }
  let chinese : Locale = { id: "zh", tag: "zh-CN", label: "中文", }
  let product = Catalog::new(english, supported=[chinese])
  product.register("en", { "auth.submit": "Sign in" })
  product.register("zh", { "auth.submit": "登录" })
  let editor = Catalog::new(english, supported=[chinese])
  editor.register("en", { "editor.bold": "Bold" })
  editor.register("zh", { "editor.bold": "粗体" })

  let combined = Catalog::merge([product, editor])
  assert_eq(combined.available_locales().map(locale => locale.id), ["en", "zh"])
  assert_eq(combined.text("en", "auth.submit"), "Sign in")
  assert_eq(combined.text("zh", "editor.bold"), "粗体")
}

///|
test "registered catalogs preserve inserted text without rescanning it" {
  let english : Locale = { id: "en", tag: "en", label: "English", }
  let catalog = Catalog::new(english)
  catalog.register("en", { "hello": "Hello {name}" })
  assert_eq(
    catalog.text("en", "hello", params={ "name": "{key} 世界 🚀" }),
    "Hello {key} 世界 🚀",
  )
}

///|
test "catalog supports locale-specific plural categories and fallback" {
  let english : Locale = { id: "en", tag: "en", label: "English", }
  let russian : Locale = { id: "ru", tag: "ru", label: "Русский", }
  let catalog = Catalog::new(english, supported=[russian])
  catalog.register("en", {
    "documents.count.one": "{count} document",
    "documents.count.other": "{count} documents",
    "auth.submit": "Sign in",
  })
  catalog.register("ru", {
    "documents.count.one": "one:{count}",
    "documents.count.few": "few:{count}",
    "documents.count.many": "many:{count}",
    "documents.count.other": "other:{count}",
  })

  assert_eq(catalog.text("ru", "documents.count", count=1), "one:1")
  assert_eq(catalog.text("ru", "documents.count", count=2), "few:2")
  assert_eq(catalog.text("ru", "documents.count", count=5), "many:5")
  assert_eq(catalog.text("ru", "auth.submit"), "Sign in")
  assert_eq(catalog.text("en", "documents.count", count=1), "1 document")
}
