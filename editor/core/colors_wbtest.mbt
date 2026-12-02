///|
test "color JSON stores semantic keys and rejects raw color values" {
  let mark : Mark = Background(LightYellow)
  assert_eq(mark.to_json().stringify(), "[\"Background\",\"lightYellow\"]")
  let restored : Mark = @json.from_json(mark.to_json())
  assert_eq(restored, mark)
  let raw_color_rejected = try {
    let _ : Mark = @json.from_json(@json.parse("[\"Foreground\",\"#245bdb\"]"))
    false
  } catch {
    _ => true
  }
  assert_true(raw_color_rejected)
  assert_eq(TextColor::from_key("#123456"), None)
  assert_eq(BackgroundColor::from_key("url(x)"), None)
  let invalid = try {
    let _ : Mark = @json.from_json(@json.parse("[\"Background\",\"#123456\"]"))
    false
  } catch {
    _ => true
  }
  assert_true(invalid)
}

///|
test "theme values resolve the same color identity and clipboard exports keys with portable fallback colors" {
  let foreground : TextColor = Blue
  let background : BackgroundColor = LightYellow
  assert_eq(foreground.key(), "blue")
  assert_eq(TextColor::from_css(foreground.dark_hex()), Some(foreground))
  assert_eq(BackgroundColor::from_css(background.dark_hex()), Some(background))
  assert_true(foreground.light_hex() != foreground.dark_hex())
  assert_true(background.light_hex() != background.dark_hex())
  let state = formatting_state()
    .apply(Select(0, 3))
    .apply(SetForeground(Some(foreground)))
    .apply(SetBackground(Some(background)))
  let fragment = state.snapshot().fragment().unwrap()
  let copied : Fragment = @json.from_json(fragment.to_json())
  assert_eq(copied, fragment)
  assert_true(fragment.html().contains("data-ourdocs-text-color=\"blue\""))
  assert_true(
    fragment.html().contains("data-ourdocs-background-color=\"lightYellow\""),
  )
  assert_true(
    fragment.html().contains("background-color:rgba(255,246,122,0.8)"),
  )
  assert_eq(
    BackgroundColor::from_css("rgba(255, 246, 122, 0.8)"),
    Some(background),
  )
  assert_false(fragment.to_json().stringify().contains("#"))
}
