///|
test "sidebar preferences clamp widths to the supported range" {
  let too_narrow : SidebarLayout = {
    width: Some(-100),
    collapsed: true,
    compact: false,
  }
  assert_true(
    too_narrow.normalized() ==
    { width: Some(200), collapsed: true, compact: false, },
  )
  let wide : SidebarLayout = {
    width: Some(900),
    collapsed: false,
    compact: false,
  }
  assert_true(
    wide.normalized() == { width: Some(480), collapsed: false, compact: false, },
  )
}

///|
test "collapse and expand preserve manual width and reset restores automatic width" {
  let initial : SidebarLayout = {
    width: None,
    collapsed: false,
    compact: false,
  }
  let resized = update_sidebar_layout(initial, ResizeSidebar(320))
  let collapsed = update_sidebar_layout(resized, ToggleSidebar)
  assert_eq(collapsed.width, Some(320))
  assert_true(collapsed.collapsed)
  let expanded = update_sidebar_layout(collapsed, ToggleSidebar)
  assert_true(!expanded.collapsed)
  assert_eq(expanded.width, Some(320))
  assert_true(update_sidebar_layout(expanded, ResetSidebar) == initial)
}

///|
test "sidebar preferences decode legacy widths and persist automatic sizing" {
  let legacy : SidebarPreference = @json.from_json({
    "width": 320,
    "collapsed": true,
  })
  assert_true(legacy == { width: Some(320), collapsed: true, })
  let automatic : SidebarPreference = { ..legacy, width: None, }
  let restored : SidebarPreference = @json.from_json(
    @json.ToJson::to_json(automatic),
  )
  assert_true(restored == automatic)
}
