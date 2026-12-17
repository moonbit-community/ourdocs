///|
fn setup_product_i18n() -> @i18n.Catalog {
  let catalog = @i18n.Catalog::merge([
    @product_locales.catalog(),
    @editor_locales.catalog(),
  ])
  @i18n.set_catalog(catalog)
  catalog
}
