# Semantic document colors

Document formatting stores a color identity independently of its displayed RGB value. `Foreground(TextColor)` supports the seven nondefault text colors. `Background(BackgroundColor)` supports the fifteen nondefault background choices. The absence of a mark means inherited text color or no highlight; default is not a stored white or black color.

```moonbit
Foreground(Blue)
Background(LightYellow)
SetForeground(Some(Blue))
SetBackground(None)
```

The JSON representation is `["Foreground", "blue"]` or `["Background", "lightYellow"]`. Shared yrs attributes likewise store `foreground: "blue"` and `background: "lightYellow"`. Commands use typed enums, and JSON/shared reads accept only supported keys. Raw HEX values and unknown keys are not valid document colors. This development-stage change intentionally has no legacy-data migration or HEX aliases; incompatible local fixtures may be reset to seed data.

## Theme resolution

The renderer attaches semantic data attributes and CSS variables such as `--blocks-text-blue` and `--blocks-background-lightYellow`. The palette and split-button preview use those same variables. `editor/theme.css` supplies light values by default and explicit mappings for `[data-theme="light"]` and `[data-theme="dark"]`. A host can place the attribute on the document root or an editor composition to select the mapping. Personal appearance settings and the top-bar appearance menu set this root attribute for the whole application; system mode follows operating-system changes. Theme preferences remain account data, separate from document state.

Switching a theme changes rendered colors without issuing document commands, delivering collaboration updates, moving the selection, or adding undo items. Future palette refinements can update a key's display mapping while preserving its document identity and active swatch state. The light appearance follows the reviewed Feishu palette; the dark mapping is a local theme adaptation.

`editor/core/colors.mbt` defines supported keys and portable light/dark RGB mappings used for export/import. Keep those values aligned with the CSS variable definitions when adjusting the product palette. Unknown keys must never fall back to an arbitrary color.

## Clipboard boundaries

Internal fragments serialize semantic keys. HTML export includes `data-ourdocs-text-color` or `data-ourdocs-background-color` alongside a portable light-theme CSS fallback. Ourdocs prefers those semantic attributes when importing its own HTML, so a later change to the fallback RGB value does not change the document identity.

External HTML without semantic attributes maps only exact current light/dark palette values to supported keys. Other custom values are dropped to the default for that attribute, including overriding an inherited parent color; text and other supported formatting remain. Colors are never approximated to the nearest swatch. Browser interop only normalizes CSS values; MoonBit decides which values are supported.

## Verification

Core tests cover key-only JSON, rejected HEX/unknown values, distinct theme mappings, and clipboard identities. Collaboration tests verify shared attributes contain keys and survive export/rejoin, concurrent foreground/background edits, and undo. Browser acceptance verifies light/dark rendered values, unchanged document/selection/undo after theme changes, active swatches, semantic HTML round trips, unsupported foreign colors, localized actions, and localized browser-native title attributes.
