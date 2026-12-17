///|
/// Load and normalize a locally stored locale using the caller's catalog.
pub fn Catalog::saved_language(self : Catalog, storage_key~ : String) -> String {
  self.locale(read_language(storage_key)).id
}

///|
/// Apply the locale to the document and persist its ID under the caller's key.
pub fn Catalog::apply_language(
  self : Catalog,
  storage_key~ : String,
  language : String,
) -> String {
  let locale = self.locale(language)
  apply_language(storage_key, locale.id, locale.tag)
  locale.id
}

///|
pub fn Catalog::set_language(self : Catalog, language : String) -> String {
  self.apply_language(storage_key="ourdocs.language", language)
}

///|
pub fn Catalog::stored_language(self : Catalog) -> String {
  self.saved_language(storage_key="ourdocs.language")
}

///|
extern "js" fn read_language(key : String) -> String =
  #|key => { try { return localStorage.getItem(key) ?? ''; } catch { return ''; } }

///|
extern "js" fn apply_language(key : String, id : String, tag : String) -> Unit =
  #|(key, id, tag) => { document.documentElement.lang = tag; try { localStorage.setItem(key, id); } catch {} }
