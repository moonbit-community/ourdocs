///|
test "editor catalog keeps its own translated messages" {
  let catalog = catalog()
  assert_eq(catalog.text("en", "editor.bold"), "Bold")
  assert_eq(catalog.text("zh", "editor.bold"), "粗体")
  assert_eq(catalog.text("zh", "editor.searchCodeLanguages"), "搜索语言")
}
