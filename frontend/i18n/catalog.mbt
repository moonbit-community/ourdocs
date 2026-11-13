///|
pub(all) struct Locale {
  id : String
  tag : String
  label : String
  messages : Map[String, String]
}

///|
pub let locales : Array[Locale] = [
  { id: "en", tag: "en", label: "English", messages: en_messages, },
  { id: "zh", tag: "zh-CN", label: "中文", messages: zh_messages, },
]

///|
pub fn locale(id : String) -> Locale {
  for entry in locales {
    if entry.id == id || entry.tag == id {
      return entry
    }
  }
  locales[0]
}

///|
fn lookup(messages : Map[String, String], key : String) -> String {
  messages.get(key).unwrap_or_else(() => en_messages.get(key).unwrap_or(key))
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
pub fn text(
  language : String,
  key : String,
  params~ : Map[String, String] = {},
  count? : Int32,
) -> String {
  translate(locale(language), key, params~, count?)
}

///|
fn translate(
  locale : Locale,
  key : String,
  params~ : Map[String, String] = {},
  count? : Int32,
) -> String {
  let values = params.copy()
  let template = if count is Some(count) {
    values["count"] = count.to_string()
    let variant = "\{key}.\{plural_category(locale.tag, count)}"
    locale.messages
    .get(variant)
    .unwrap_or_else(() => {
      locale.messages
      .get("\{key}.other")
      .unwrap_or_else(() => {
        lookup(en_messages, "\{key}.\{plural_category("en", count)}")
      })
    })
  } else {
    lookup(locale.messages, key)
  }
  interpolate(template, values)
}
