# Sidebar layout

The signed-in shell owns sidebar layout independently of the selected space or
document route. The default width is 248px, clamped to 200–400px and further
bounded by viewport space for the main content. Preferences use an account-scoped
local-storage key; failures leave the current interaction available.

Dragging the outer separator updates the grid track in place and saves on
release. Pointer capture preserves the drag across the page. Cancellation,
focus loss or unmount restores the previous width. Left/Right adjust by 8px,
Shift+Left/Right by 32px, Home/End select limits, and Enter or a double click
restore the default. Escape cancels an active pointer resize.

The separator exposes its vertical orientation, controlled sidebar, bounds and
current value. It receives keyboard focus on pointer press. The resize edge
is unavailable in the compact mobile header, which retains normal navigation.

The space switcher sits at the bottom of the sidebar and opens its menu upward. Account identity, personal settings and sign out sit beside language and appearance controls in the top-right header.

The collapse button reveals on sidebar hover or keyboard focus, with reserved space and a visible control on touch devices. Its icon center aligns with the space-switcher chevron. Collapse and expand buttons use matching rounded panel icons and translated
accessible names and tooltips. Collapsing hides the sidebar and removes its grid
track, closes its popovers and moves focus to the top-bar expand button.
Expanding restores the stored width and moves focus back to the collapse button.
Neither action recreates the document editor, session, selection or undo state.

The sidebar layout browser test covers live dragging, keyboard adjustment,
cancellation, refresh persistence, navigation, focus, theme and mobile behavior.
