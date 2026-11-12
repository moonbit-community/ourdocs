# Shared menu component

`frontend/menu` owns menu behavior independently of editor commands. Hosts provide a tree of stable item IDs, translated labels, optional details/icons, disabled items and separators. A pure reducer returns either updated state, a command ID, or dismissal with an explicit focus-return policy.

The active item at each level, expanded submenu path and keyboard navigation depth are separate. Hover previews children while keeping navigation in the parent; Right/Enter/Space enters children. Activating a parent with the keyboard also previews its submenu. Up/Down wrap among enabled items, Home/End select boundaries, Left/Escape returns to a parent, and Escape at the root dismisses. Tab dismisses without executing an item or trapping focus. Typeahead supports prefixes and repeated-character cycling. Dynamic menu changes reconcile stable identities and retire invalid paths.

The editor adapter supplies block capabilities and maps returned command IDs into domain actions. Menu state contains no block types, document offsets, selection rules or editor commands. Pointer and keyboard paths use the same reducer and action availability checks.
