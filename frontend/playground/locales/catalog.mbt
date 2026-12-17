///|
pub fn catalog() -> @i18n.Catalog {
  let fallback : @i18n.Locale = { id: "en", tag: "en", label: "English", }
  let chinese : @i18n.Locale = { id: "zh", tag: "zh-CN", label: "中文", }
  let catalog = @i18n.Catalog::new(fallback, supported=[chinese])
  catalog.register("en", demo_en_messages)
  catalog.register("zh", demo_zh_messages)
  catalog
}
