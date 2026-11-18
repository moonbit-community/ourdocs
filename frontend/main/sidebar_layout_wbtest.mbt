///|
test "sidebar preferences clamp malformed widths without losing collapse state" {
  assert_eq(
    SidebarLayout::{ width: -100, collapsed: true, }.normalized().width,
    200,
  )
  assert_eq(
    SidebarLayout::{ width: 900, collapsed: false, }.normalized().width,
    400,
  )
}

///|
test "collapse and expand preserve resized width and reset returns to the default" {
  let initial : SidebarLayout = { width: 248, collapsed: false, }
  let resized = update_sidebar_layout(initial, ResizeSidebar(320))
  let collapsed = update_sidebar_layout(resized, ToggleSidebar)
  assert_eq(collapsed.width, 320)
  assert_true(collapsed.collapsed)
  let expanded = update_sidebar_layout(collapsed, ToggleSidebar)
  assert_true(!expanded.collapsed)
  assert_eq(expanded.width, 320)
  assert_eq(update_sidebar_layout(expanded, ResetSidebar).width, 248)
}
