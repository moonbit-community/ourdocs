///|
#derive(Eq, Debug)
pub(all) enum TextColor {
  Gray
  Red
  Orange
  Yellow
  Green
  Blue
  Purple
}

///|
pub fn TextColor::key(self : TextColor) -> String {
  match self {
    Gray => "gray"
    Red => "red"
    Orange => "orange"
    Yellow => "yellow"
    Green => "green"
    Blue => "blue"
    Purple => "purple"
  }
}

///|
pub fn TextColor::light_hex(self : TextColor) -> String {
  match self {
    Gray => "#8f959e"
    Red => "#d83931"
    Orange => "#de7802"
    Yellow => "#dc9b04"
    Green => "#2ea121"
    Blue => "#245bdb"
    Purple => "#6425d0"
  }
}

///|
pub fn TextColor::dark_hex(self : TextColor) -> String {
  match self {
    Gray => "#aeb4bf"
    Red => "#ff8f87"
    Orange => "#ffb86b"
    Yellow => "#f5d76e"
    Green => "#86d780"
    Blue => "#95b8ff"
    Purple => "#c5a0ff"
  }
}

///|
pub fn TextColor::css_value(self : TextColor) -> String {
  "var(--blocks-text-\{self.key()}, \{self.light_hex()})"
}

///|
pub fn TextColor::from_key(value : String) -> TextColor? {
  match value {
    "gray" => Some(Gray)
    "red" => Some(Red)
    "orange" => Some(Orange)
    "yellow" => Some(Yellow)
    "green" => Some(Green)
    "blue" => Some(Blue)
    "purple" => Some(Purple)
    _ => None
  }
}

///|
/// External HTML colors are accepted only when they match a product theme swatch.
pub fn TextColor::from_css(value : String) -> TextColor? {
  match value.to_lower() {
    "#8f959e" | "#aeb4bf" => Some(Gray)
    "#d83931" | "#ff8f87" => Some(Red)
    "#de7802" | "#ffb86b" => Some(Orange)
    "#dc9b04" | "#f5d76e" => Some(Yellow)
    "#2ea121" | "#86d780" => Some(Green)
    "#245bdb" | "#95b8ff" => Some(Blue)
    "#6425d0" | "#c5a0ff" => Some(Purple)
    _ => None
  }
}

///|
pub impl ToJson for TextColor with fn to_json(self) {
  @json.Json::string(self.key())
}

///|
pub impl @json.FromJson for TextColor with fn from_json(json, path) {
  let value : String = @json.from_json(json, path~)
  match TextColor::from_key(value) {
    Some(color) => color
    None => raise @json.JsonDecodeError((path, "Unsupported text color key."))
  }
}

///|
pub extend TextColor with Eq::{equal, not_equal}

///|
pub extend TextColor with @debug.Debug::{to_repr}

///|
pub extend TextColor with ToJson::{to_json}

///|
pub extend TextColor with @json.FromJson::{from_json}

///|
#derive(Eq, Debug)
pub(all) enum BackgroundColor {
  LightGray
  LightRed
  LightOrange
  LightYellow
  LightGreen
  LightBlue
  LightPurple
  Gray
  DarkGray
  Red
  Orange
  Yellow
  Green
  Blue
  Purple
}

///|
pub fn BackgroundColor::key(self : BackgroundColor) -> String {
  match self {
    LightGray => "lightGray"
    LightRed => "lightRed"
    LightOrange => "lightOrange"
    LightYellow => "lightYellow"
    LightGreen => "lightGreen"
    LightBlue => "lightBlue"
    LightPurple => "lightPurple"
    Gray => "gray"
    DarkGray => "darkGray"
    Red => "red"
    Orange => "orange"
    Yellow => "yellow"
    Green => "green"
    Blue => "blue"
    Purple => "purple"
  }
}

///|
pub fn BackgroundColor::light_hex(self : BackgroundColor) -> String {
  match self {
    LightGray => "#f2f3f5"
    LightRed => "#fbbfbc"
    LightOrange => "#feddb6"
    LightYellow => "#fff895"
    LightGreen => "#c5f1c1"
    LightBlue => "#cfddfe"
    LightPurple => "#dcc9fc"
    Gray => "#e5e6e9"
    DarkGray => "#bbbfc4"
    Red => "#f76964"
    Orange => "#ffa53d"
    Yellow => "#ffe928"
    Green => "#62d256"
    Blue => "#9ebbfe"
    Purple => "#c4a4fa"
  }
}

///|
pub fn BackgroundColor::dark_hex(self : BackgroundColor) -> String {
  match self {
    LightGray => "#353940"
    LightRed => "#563532"
    LightOrange => "#56412c"
    LightYellow => "#514b28"
    LightGreen => "#304b34"
    LightBlue => "#303f5b"
    LightPurple => "#443554"
    Gray => "#444951"
    DarkGray => "#565d68"
    Red => "#7c3d39"
    Orange => "#75502b"
    Yellow => "#6c5e25"
    Green => "#365c36"
    Blue => "#354f78"
    Purple => "#593d77"
  }
}

///|
pub fn BackgroundColor::css_value(self : BackgroundColor) -> String {
  "var(--blocks-background-\{self.key()}, \{self.light_hex()})"
}

///|
pub fn BackgroundColor::from_key(value : String) -> BackgroundColor? {
  match value {
    "lightGray" => Some(LightGray)
    "lightRed" => Some(LightRed)
    "lightOrange" => Some(LightOrange)
    "lightYellow" => Some(LightYellow)
    "lightGreen" => Some(LightGreen)
    "lightBlue" => Some(LightBlue)
    "lightPurple" => Some(LightPurple)
    "gray" => Some(Gray)
    "darkGray" => Some(DarkGray)
    "red" => Some(Red)
    "orange" => Some(Orange)
    "yellow" => Some(Yellow)
    "green" => Some(Green)
    "blue" => Some(Blue)
    "purple" => Some(Purple)
    _ => None
  }
}

///|
// Feishu exports these swatches as translucent colors. Its HTML importer
// recognizes these exact values; the opaque swatches already match ours.
let clipboard_background_aliases : Array[(BackgroundColor, String)] = [
  (LightOrange, "rgba(254,212,164,0.8)"),
  (LightYellow, "rgba(255,246,122,0.8)"),
  (LightGreen, "rgba(183,237,177,0.8)"),
  (LightBlue, "rgba(186,206,253,0.7)"),
  (LightPurple, "rgba(205,178,250,0.7)"),
  (Gray, "rgba(222,224,227,0.8)"),
  (Blue, "rgba(78,131,253,0.55)"),
  (Purple, "rgba(147,90,246,0.55)"),
]

///|
fn BackgroundColor::clipboard_css(self : BackgroundColor) -> String {
  clipboard_background_aliases
  .iter()
  .find_first(pair => pair.0 == self)
  .map(pair => pair.1)
  .unwrap_or(self.light_hex())
}

///|
/// External HTML colors must match a theme swatch or a known clipboard alias.
pub fn BackgroundColor::from_css(value : String) -> BackgroundColor? {
  match value.to_lower() {
    "#f2f3f5" | "#353940" => Some(LightGray)
    "#fbbfbc" | "#563532" => Some(LightRed)
    "#feddb6" | "#56412c" => Some(LightOrange)
    "#fff895" | "#514b28" => Some(LightYellow)
    "#c5f1c1" | "#304b34" => Some(LightGreen)
    "#cfddfe" | "#303f5b" => Some(LightBlue)
    "#dcc9fc" | "#443554" => Some(LightPurple)
    "#e5e6e9" | "#444951" => Some(Gray)
    "#bbbfc4" | "#565d68" => Some(DarkGray)
    "#f76964" | "#7c3d39" => Some(Red)
    "#ffa53d" | "#75502b" => Some(Orange)
    "#ffe928" | "#6c5e25" => Some(Yellow)
    "#62d256" | "#365c36" => Some(Green)
    "#9ebbfe" | "#354f78" => Some(Blue)
    "#c4a4fa" | "#593d77" => Some(Purple)
    css if css.has_prefix("rgba(") => {
      let css = css.replace_all(old=" ", new="")
      clipboard_background_aliases
      .iter()
      .find_first(pair => pair.1 == css)
      .map(pair => pair.0)
    }
    _ => None
  }
}

///|
pub impl ToJson for BackgroundColor with fn to_json(self) {
  @json.Json::string(self.key())
}

///|
pub impl @json.FromJson for BackgroundColor with fn from_json(json, path) {
  let value : String = @json.from_json(json, path~)
  match BackgroundColor::from_key(value) {
    Some(color) => color
    None =>
      raise @json.JsonDecodeError((path, "Unsupported background color key."))
  }
}

///|
pub extend BackgroundColor with Eq::{equal, not_equal}

///|
pub extend BackgroundColor with @debug.Debug::{to_repr}

///|
pub extend BackgroundColor with ToJson::{to_json}

///|
pub extend BackgroundColor with @json.FromJson::{from_json}
