///|
extern "js" fn apple_platform() -> Bool =
  #|()=>/Mac|iPhone|iPad|iPod/i.test(navigator.userAgentData?.platform||navigator.platform||'')

///|
pub fn shortcut(
  key : String,
  primary~ : Bool = false,
  shift~ : Bool = false,
) -> @html.Html {
  let apple = apple_platform()
  let keys = []
  if primary {
    keys.push(if apple { ("⌘", "Command") } else { ("Ctrl", "Control") })
  }
  if shift {
    keys.push(if apple { ("⇧", "Shift") } else { ("Shift", "Shift") })
  }
  keys.push((key, key))
  @html.span(
    class="ui-shortcut",
    attrs=@html.Attrs::build().aria_label(keys.map(pair => pair.1).join(" + ")),
    keys.mapi((index, pair) => {
      @html.fragment([
        if index > 0 && !apple {
          @html.span(class="ui-shortcut-plus", "+")
        } else {
          @html.nothing
        },
        @html.node(
          "kbd",
          @html.Attrs::build().aria_hidden("true"),
          @html.text(pair.0),
        ),
      ])
    }),
  )
}
