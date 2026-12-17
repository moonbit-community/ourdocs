///|
pub(all) struct Locale {
  id : String
  tag : String
  label : String
}

///|
struct Catalog {
  fallback : Locale
  locales : Map[String, Locale]
  locale_order : Array[String]
  messages : Map[String, Map[String, String]]
}

///|
let active_catalog : Ref[Catalog?] = { val: None, }

///|
pub fn Catalog::new(
  fallback : Locale,
  supported~ : Array[Locale] = [],
) -> Catalog {
  let locales : Map[String, Locale] = Map([])
  let locale_order = []
  locales[fallback.id] = fallback
  locale_order.push(fallback.id)
  for locale in supported {
    if !locales.contains(locale.id) {
      locale_order.push(locale.id)
    }
    locales[locale.id] = locale
  }
  { fallback, locales, locale_order, messages: Map([]), }
}

///|
pub fn Catalog::register_locale(self : Catalog, locale : Locale) -> Unit {
  if !self.locales.contains(locale.id) {
    self.locale_order.push(locale.id)
  }
  self.locales[locale.id] = locale
}

///|
pub fn Catalog::locale(self : Catalog, id : String) -> Locale {
  if self.locales.get(id) is Some(locale) {
    return locale
  }
  for _, locale in self.locales {
    if locale.tag == id {
      return locale
    }
  }
  self.fallback
}

///|
pub fn Catalog::available_locales(self : Catalog) -> Array[Locale] {
  self.locale_order.map(id => self.locales[id])
}

///|
/// Return a catalog containing each source's registered locales and messages.
pub fn Catalog::merge(catalogs : Array[Catalog]) -> Catalog {
  guard catalogs.length() > 0 else {
    abort("Cannot merge an empty catalog list")
  }
  let first = catalogs[0]
  let locale_ids = Set([])
  let locales : Array[Locale] = []
  for catalog in catalogs {
    for id in catalog.locale_order {
      let locale = catalog.locales[id]
      if !locale_ids.contains(locale.id) {
        locale_ids.insert(locale.id)
        locales.push(locale)
      }
    }
  }
  let merged = Catalog::new(first.fallback, supported=locales)
  for catalog in catalogs {
    for id, messages in catalog.messages {
      merged.register(id, messages)
    }
  }
  merged
}

///|
/// Set the catalog used by the UI entry point.
pub fn set_catalog(catalog : Catalog) -> Unit {
  active_catalog.val = Some(catalog)
}

///|
fn current_catalog() -> Catalog {
  active_catalog.val.unwrap_or_else(() => {
    abort("The UI message catalog has not been initialized")
  })
}

///|
pub fn text(
  language : String,
  key : String,
  params~ : Map[String, String] = {},
  count? : Int32,
) -> String {
  current_catalog().text(language, key, params~, count?)
}

///|
pub fn locale(language : String) -> Locale {
  current_catalog().locale(language)
}

///|
pub fn locales() -> Array[Locale] {
  current_catalog().available_locales()
}

///|
pub fn set_language(language : String) -> String {
  current_catalog().set_language(language)
}

///|
pub fn stored_language() -> String {
  current_catalog().stored_language()
}

///|
/// Register a set of messages for a locale. Later registrations replace matching keys.
pub fn Catalog::register(
  self : Catalog,
  id : String,
  messages : Map[String, String],
) -> Unit {
  let locale = self.locale(id)
  guard self.locales.contains(locale.id) &&
    (locale.id == id || locale.tag == id) else {
    abort("Unknown catalog locale: \{id}")
  }
  let catalog = match self.messages.get(locale.id) {
    Some(catalog) => catalog
    None => {
      let catalog = Map([])
      self.messages[locale.id] = catalog
      catalog
    }
  }
  for key, message in messages {
    catalog[key] = message
  }
}

///|
fn Catalog::lookup(self : Catalog, locale : Locale, key : String) -> String? {
  self.messages.get(locale.id).bind(messages => messages.get(key))
}

///|
extern "js" fn plural_category(tag : String, count : Int32) -> String =
  #|(tag, count) => new Intl.PluralRules(tag).select(count)

///|
// Replace named placeholders once; inserted values are never parsed again.
fn interpolate(template : String, params : Map[String, String]) -> String {
  let output = StringBuilder()
  let mut cursor = 0
  let mut literal_start = 0
  while cursor < template.length() {
    if template[cursor] == '{' {
      let mut end = cursor + 1
      while end < template.length() && template[end] != '}' {
        end = end + 1
      }
      if end < template.length() {
        let name = template[cursor + 1:end].to_owned()
        if params.get(name) is Some(value) {
          output.write_string(template[literal_start:cursor].to_owned())
          output.write_string(value)
          cursor = end + 1
          literal_start = cursor
          continue
        }
      }
    }
    cursor = cursor + 1
  }
  output.write_string(template[literal_start:].to_owned())
  output.to_string()
}

///|
pub fn Catalog::text(
  self : Catalog,
  language : String,
  key : String,
  params~ : Map[String, String] = {},
  count? : Int32,
) -> String {
  let locale = self.locale(language)
  let values = params.copy()
  let template = if count is Some(count) {
    values["count"] = count.to_string()
    let variant = "\{key}.\{plural_category(locale.tag, count)}"
    match self.lookup(locale, variant) {
      Some(message) => message
      None =>
        match self.lookup(locale, "\{key}.other") {
          Some(message) => message
          None => {
            let fallback = "\{key}.\{plural_category(self.fallback.tag, count)}"
            match self.lookup(self.fallback, fallback) {
              Some(message) => message
              None => self.lookup(self.fallback, "\{key}.other").unwrap_or(key)
            }
          }
        }
    }
  } else {
    match self.lookup(locale, key) {
      Some(message) => message
      None => self.lookup(self.fallback, key).unwrap_or(key)
    }
  }
  interpolate(template, values)
}
