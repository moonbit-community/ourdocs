# Shared menu component

`frontend/base_ui/menu` owns menu behavior independently of editor commands. Hosts provide a tree of stable item IDs, translated labels, optional details/icons, disabled items and separators. A pure reducer returns either updated state, a command ID, or dismissal with an explicit focus-return policy.

The active item at each level, expanded submenu path and keyboard navigation depth are separate. Hover previews children while keeping navigation in the parent; Right/Enter/Space enters children. Activating a parent with the keyboard also previews its submenu. Up/Down wrap among enabled items, Home/End select boundaries, Left/Escape returns to a parent, and Escape at the root dismisses. Tab dismisses without executing an item or trapping focus. Typeahead supports prefixes and repeated-character cycling. Dynamic menu changes reconcile stable identities and retire invalid paths.

The editor adapter supplies block capabilities and maps returned command IDs into domain actions. Menu state contains no block types, document offsets, selection rules or editor commands. Pointer and keyboard paths use the same reducer and action availability checks.

The shared renderer uses `menu`/`menuitem` semantics for command menus and `listbox`/`option` for inline suggestions. Command menus focus their active panel using `aria-activedescendant`; suggestions retain text input focus. The scoped browser subscription forwards native events to the reducer, maintains focus and option scrolling, and cleans up listeners/observers on unmount. Triggers declare a menu ID and opaque target; ArrowDown/ArrowUp opens at the first/last enabled item. Hover previews, click activates, and escaping nested menus restores parent navigation without executing a command.

Submenus use their parent item as a positioning reference. Inside the editor, command menus use fixed viewport coordinates and manual popovers where supported, so document scroll containers cannot clip them. Other hosts use CSS anchor positioning with a coordinate fallback. Shared menu styles live in the bundled editor theme.

Menu navigation cancels browser key scrolling and focuses panels with `preventScroll`. Revealing an active item adjusts only its own option list, never calls `scrollIntoView`, and never changes the page or an enclosing editor scroller. Menu scroll containers also contain wheel scroll chaining. Browser acceptance verifies root and nested menus against both page and nested editor scroll offsets.

Triggers support a cancellable 400 ms hover preview without stealing input focus. Clicking opens immediately and enters keyboard navigation. Pointer leave/cancel, pointer down, dragging, read-only/IME suspension and disposal cancel delayed opens. A trigger-anchored root menu opens beside its actual handle, and the shared component clamps or flips it at viewport edges.

A parent may declare a default action as well as children. Pointer click and Enter/Space run that default action; hover previews the children and Right enters them. Items without a default action retain ordinary submenu behavior.

An open trigger menu locks its source against hover-driven transfers, including other mounted menu hosts. The shared browser adapter cancels pending hover opens and publishes a scoped trigger lock; hosts respect that lock before changing pointer-owned affordances. Closing/unmounting retires the lock, while deliberate click/focus may transfer ownership.

Compact menu option lists use `scrollbar-gutter: auto` and thin native scrollbars. Unlike stable page and sidebar scrollers, a short menu never reserves an empty right-side track. Overflow remains scrollable by pointer, wheel and keyboard using the platform scrollbar behavior.
