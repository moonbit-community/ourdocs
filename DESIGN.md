---
name: Ourdocs
description: Shared knowledge, quietly organized.
colors:
  text: '#1f2329'
  muted: '#646a73'
  accent: '#245bdb'
  accent-hover: '#1746b2'
  selected: '#eaf0ff'
  sidebar: '#f7f8fa'
  border: '#e4e7ed'
  paper: '#fff'
  error: '#a9262c'
  hover-surface: '#f0f2f5'
  field-border: '#858e9c'
  overlay: '#ffffff'
  overlay-border: '#8a929e'
  overlay-hover: '#f0f2f5'
  dark-text: '#ebebeb'
  dark-muted: '#c0c0c0'
  dark-accent: '#8ab4ff'
  dark-accent-hover: '#b7cfff'
  dark-selected: '#173166'
  dark-sidebar: '#111111'
  dark-border: '#434343'
  dark-paper: '#1a1a1a'
  dark-error: '#ff9ca2'
  dark-hover-surface: '#303030'
  dark-field-border: '#808080'
  dark-overlay: '#292929'
  dark-overlay-border: '#737373'
  dark-overlay-hover: '#373737'
  tooltip-background: '#1f2329'
  tooltip-foreground: '#ffffff'
  dark-tooltip-background: '#ebebeb'
  dark-tooltip-foreground: '#1a1a1a'
typography:
  body:
    fontFamily: '-apple-system, BlinkMacSystemFont, Segoe UI, PingFang SC, Microsoft YaHei, sans-serif'
    fontSize: '14px'
    fontWeight: 400
    lineHeight: 1.5
  reading:
    fontSize: '16px'
    fontWeight: 400
    lineHeight: 1.6
  title:
    fontSize: '30px'
    fontWeight: 650
    lineHeight: 1.35
    letterSpacing: '-.025em'
  reader-title:
    fontSize: '32px'
    fontWeight: 650
    lineHeight: 1.35
    letterSpacing: '-.025em'
  label:
    fontSize: '13px'
    fontWeight: 550
  editor-heading-1:
    fontSize: '32px'
    fontWeight: 650
    lineHeight: 1.35
    letterSpacing: '-.025em'
  editor-heading-2:
    fontSize: '26px'
    fontWeight: 650
    lineHeight: 1.35
    letterSpacing: '-.025em'
  editor-heading-3:
    fontSize: '22px'
    fontWeight: 650
    lineHeight: 1.35
    letterSpacing: '-.025em'
  editor-heading-4:
    fontSize: '18px'
    fontWeight: 650
    lineHeight: 1.35
    letterSpacing: '-.025em'
  placeholder:
    fontSize: '14px'
    fontWeight: 400
    lineHeight: 1.5
rounded:
  small: '4px'
  control: '6px'
  overlay: '8px'
spacing:
  handle-gap: '6px'
  compact: '8px'
  control: '12px'
  block: '12px'
  gutter: '20px'
  section: '24px'
  wide: '32px'
components:
  button-primary:
    backgroundColor: '{colors.accent}'
    textColor: '{colors.paper}'
    rounded: '{rounded.control}'
    padding: '10px 20px'
  button-primary-hover:
    backgroundColor: '{colors.accent-hover}'
  button-text:
    textColor: '{colors.accent}'
    rounded: '{rounded.small}'
    padding: '7px 14px'
  input:
    backgroundColor: '{colors.paper}'
    textColor: '{colors.text}'
    rounded: '{rounded.control}'
    height: '44px'
    padding: '0 12px'
  navigation-selected:
    backgroundColor: '{colors.selected}'
    textColor: '{colors.accent}'
    rounded: '{rounded.control}'
    padding: '9px 12px'
  overlay-panel:
    backgroundColor: '{colors.overlay}'
    textColor: '{colors.text}'
    rounded: '{rounded.overlay}'
  overlay-panel-dark:
    backgroundColor: '{colors.dark-overlay}'
    textColor: '{colors.dark-text}'
    rounded: '{rounded.overlay}'
  selection-toolbar:
    backgroundColor: '{colors.overlay}'
    textColor: '{colors.text}'
    rounded: '{rounded.control}'
    padding: '5px'
  tooltip:
    backgroundColor: '{colors.tooltip-background}'
    textColor: '{colors.tooltip-foreground}'
    padding: '6px 9px'
  tooltip-dark:
    backgroundColor: '{colors.dark-tooltip-background}'
    textColor: '{colors.dark-tooltip-foreground}'
    padding: '6px 9px'
---

# Design System: Ourdocs

## Overview

**Creative North Star: "Shared knowledge, quietly organized"**

Ourdocs follows the user-selected Feishu Docs direction: quiet utility surfaces, precise gray chrome, blue interaction states, and a calm reading area. Light and dark appearances preserve the same visual hierarchy. The workspace favors compact navigation and scanning; the editor gives document text more room. Platform UI typography supports English and Chinese.

**Key Characteristics:**
- White content and pale gray navigation in light appearance; neutral charcoal content and darker navigation in dark appearance.
- Compact utilities and metadata, spacious reading text.
- Blue identifies actions and selection; borders organize surfaces.
- Responsive navigation preserves a route back from the reader.

## Colors

### Primary

Action Blue (`accent`) marks primary controls, links on hover, document icons, and selected navigation. Its darker hover companion supplies feedback; pale selection blue fills active navigation and icon tiles.

**The Action Blue Rule.** Use blue for actionable elements and selected locations; keep ordinary prose in the text neutral.

### Neutral

Ink (`text`) carries headings and content. Slate (`muted`) carries descriptions, metadata, and placeholders. White (`paper`) is the content surface; pale gray (`sidebar`) separates navigation. The border neutral divides tables, headers, and account areas. Stable pastel space avatars identify workspaces; blue remains the action color.

In dark appearance, near-white ink and lighter secondary gray sit on neutral charcoal paper. Menus and table headers lift to a lighter neutral, while fields and table grids use stronger edges than workspace separators. Blue identifies focus and selected controls.

Error red (`error`) appears with a pale red banner and an alert icon. Failure messages remain readable as text rather than relying on color alone.

## Typography

Use the platform UI stack in `body`, including the existing Chinese fallbacks. Code samples use the platform monospace stack. There is no separate display family.

Utility text uses the `body` and `label` roles, with smaller secondary metadata. Editable document prose uses the `reading` role at 16px with 1.6 line height. The document title uses 27px when the paper is 570px wide or narrower; editable prose keeps the same line height. Body headings use four `editor-heading-*` roles (32, 26, 22 and 18px). H2–H4 are the ordinary insertion choices; H1 remains available through Markdown and explicit `/h1` search. On mobile these sizes are 27, 24, 21 and 18px. The title field uses the same wrapping metrics in display and edit states, with an out-of-flow action panel above the title. Placeholder hints use the smaller `placeholder` role and align vertically with the active empty paragraph.

**The Operate and Read Rule.** Keep workspace utilities compact and document paragraphs spacious.

## Layout

The desktop sidebar starts at 25% of the viewport width, bounded by 200px and 480px. Pointer and keyboard resizing can widen it to 480px whenever at least 580px remains for the main column. The centered document paper remains capped at 760px, with reading gutters that grow with the viewport. A double-click or Enter on the separator restores automatic sizing. Width and collapse preferences persist per account on the current device.

The collapse action aligns with the space-switcher chevron and reveals on sidebar hover or keyboard focus, with a visible control on touch devices. The sidebar slides as a unit while the main column follows its edge (220ms to open, 180ms to close). On compact screens, the controls fade in. Reduced motion switches immediately, and dragging always follows the pointer directly. The expand control appears in the 64px top bar. Toggling preserves the mounted document editor. The separator also supports arrows, Shift+arrows, Home/End, and Escape cancellation during pointer resizing. The document list has a maximum content width of 960px.

At 1100px, workspace gutters tighten and the list emphasizes document names over the space overview. At 820px, the workspace switcher and top bar share one 56px row and reading gutters become more compact. The switcher identifies the current space and retains a 12px viewport inset when open. The document page retains its workspace back link. At 420px and below, language and appearance are available under Preferences in the account menu. The document table hides owner and date as its own available width decreases and keeps the name header accessible when its visual row disappears. Narrow and touch lists expose grips in a dedicated reorder mode, and revealing a row menu never changes the sidebar title width.

Desktop sign-in uses an introduction and preview illustration beside a form capped at 380px. Preserve the same controls and language and appearance menus when the layout collapses.

Document siblings share the `block` spacing token (12px), including paragraphs, quotes, lists, code, media and tables. The same spacing contract applies inside quotes and table cells. A block drag dims the source and opens a one-line placeholder with the same sibling spacing at insertion points. Dropping onto an empty paragraph outlines its existing slot for replacement. The original slot gets an outline around the full-opacity source. All three frames use the same dashed stroke and 4px radius. List frames include the marker gutter. Editor controls sit outside document flow and do not contribute to block spacing. Page, sidebar and long-lived form scrollers reserve stable gutters; compact overlays and horizontal table and code scrollers reserve no extra gutter.

## Elevation & Depth

Application structure is flat: content paper, contrasting navigation, subtle hover fills, and thin borders. Transient panels use the shared overlay surface, explicit edge and soft downward shadow so they remain distinguishable from the document in either appearance. The sign-in illustration retains its faint paper shadow.

**The Quiet Surface Rule.** Use tonal separation and thin borders for application structure. Reserve elevation for transient panels, drag previews and the sign-in illustration; positioning wrappers stay transparent.

Menus, toolbars and action panels share `--ui-overlay-background`, `--ui-overlay-border`, `--ui-overlay-hover` and `--ui-overlay-shadow` from `frontend/base_ui/base.css` through host theme tokens. Their light and dark surface, edge and hover colors are recorded in the frontmatter; shadow values live in the sidecar. Space switching, preference pickers, document actions, editor menus, selection toolbars, color/link panels, transient feedback and drag previews use this contract. Forced colors substitute a system-color outline because shadows disappear. The image viewer retains its dedicated near-black viewing stage and modal backdrop.

## Shapes

Controls and navigation use softly rounded rectangles (`control`); language and text buttons use the smaller corner token. Identity avatars may be circular or softly rounded squares. Icons share an outlined 24×24 SVG coordinate system with rounded caps and joins; rendered dimensions vary by context.

## Components

### Buttons

Primary buttons use Action Blue with white text in light appearance and dark ink on the lighter blue fill in dark appearance. Medium label weight and the theme's accent-hover color provide feedback. Text buttons use blue text with a selected hover fill; icon buttons use neutral text and the shared hover fill. Busy buttons are disabled, use a waiting cursor, and reduce opacity.

### Inputs / Fields

Fields use the current paper fill, a distinct neutral stroke, the control corner, and readable muted placeholders. Field strokes have more contrast than layout dividers. Hover strengthens the stroke; focus changes the border to blue. Labels remain close above their fields. Buttons, links, and inputs have a visible keyboard outline with an offset.

Workspace controls share the `--ui-focus-color`, `--ui-focus-width`, and `--ui-focus-offset` tokens in `frontend/public/styles.css`. Native controls inherit the keyboard outline automatically. Apply `ui-focus-inset` to rows whose surrounding container would clip the outline, and `ui-compact-field` to search inputs that show focus along their lower edge. Forced-colors mode uses the system highlight. The document body indicates editing focus with its caret and text selection.

### Navigation

Rows combine outlined icons and compact labels. Selection changes both text and fill; document names truncate in the sidebar. Language and appearance use anchored menus with an explicit current choice. Icon-only actions retain accessible names.

### Document List and Reader

The list is a semantic table with 15px linked titles, 12px muted summaries and metadata, thin row dividers, and a pale row hover state. The document page uses a centered article with wrapping titles and spacious prose. The toolbar next to Share shows up to three other online viewers, with overlapping avatars and a `+N` count for any additional viewers. Hover an avatar to see the person's name or activate the stack to list everyone online by account. The document actions menu opens **Document information**, which shows the author and saved contributors. The save status combines connection, body acknowledgments and title drafts. Its tooltip shows automatic-save details or failure instructions. A retry action appears only for body-save errors. Ctrl+S / Cmd+S show localized toast feedback, while ordinary automatic saves stay quiet. See [Document editor](docs/document-editor.md) for the surface contract.

Native dialogs share the frontend modal component for dismissal, focus and scroll containment. Confirmations give Cancel the initial focus and keep errors beside the action. The image viewer keeps its dedicated stage. On narrow screens, workspace navigation, notifications and document tools use the same bottom sheet chrome and slide-in motion. Each panel provides its own content and uses the same stationary presentation with reduced motion.

The share dialog groups link creation, active links and people with access. Role labels use a subdued fill for read-only access and an accent fill for edit access. Revocation uses a secondary text action in the error color.

### Feedback

Errors use a text banner and alert icon. Empty states use an icon, heading, and explanation. Loading combines a status message and spinner. Reduced-motion preferences disable animation and transitions.

### Dropdowns and popovers

Single-line options and commands use the same 40px row on desktop and 44px with a coarse pointer. Menu panels use a 6px inner edge and 8px corners. Inside a row, use a 10px text inset and a consistent icon column; keep icons optically smaller than their slots. Inset row highlights by 1px at the top and bottom so adjacent states remain distinct without shrinking the hit area. Groups separate with a single divider and 6px on either side. Keep search, identity, and help visually secondary, and let lists scroll within their panel. Editor choices with a description use a 48px minimum; allow long labels and descriptions to wrap.

### Space switcher

On desktop the space identity sits at the bottom of the sidebar, separate from account controls in the top-right header. It is one button with a letter avatar (34px on desktop, 24px in the narrow header), the current space name, and a small chevron. Its popup uses the shared menu edge and shadow in both appearances. Space rows use a 56px minimum for the dedicated grip, avatar, name, secondary personal/shared label, and trailing current-space check. The single-line commands below the divider use the standard menu row.

Avatars derive a stable pastel color from the space ID: blue (`#dce8fb` / `#344f81`), green (`#d6edde` / `#35604e`), amber (`#fae8b8` / `#725522`), rose (`#f6dce5` / `#754855`), violet (`#e4defa` / `#514783`), or teal (`#d7edf1` / `#3a606b`). These colors identify spaces; blue remains the action color. Use 14px names, 12px secondary labels, 7px avatar corners and 8px trigger corners. The popup opens above the switcher with their right edges aligned where space allows. It can open below and shifts horizontally to keep a 12px viewport inset. The popup width is 320px, capped by viewport width, and its list scrolls independently.

Dragging uses a pointer-captured grip, a midpoint-based insertion line, and a single move on release. Grips appear only while their own space row is hovered, focused, or being dragged, with visible grips on touch devices. Their reserved slot keeps row alignment stable. The order belongs to the signed-in account and saves on the server. Arrow keys on a focused grip provide the same ordering action, Escape cancels a drag, and save failures restore the prior order. Keyed rows preserve DOM identity and focus; motion respects reduced-motion preferences.


### Personal and space settings

Settings align navigation and section dividers on one column, up to 680px wide; fields cap at 480px. The selected tab names the section, and save actions sit below their associated fields. Profile photos use an 80px round preview (64px on mobile), an explicit upload/confirm action, and a remove action. Language and time zone use the same anchored popover picker as the quick controls; the time-zone picker adds search. Appearance presents three labeled miniatures for light, dark, and system modes, with the selection mark inside the miniature area so it cannot cover the label. Security and membership actions use explicit labels, bounded form feedback, and modal confirmation for leaving a space or removing a collaborator.

Dark appearance uses the `dark-paper`, `dark-sidebar`, `dark-text`, `dark-muted`, `dark-accent` and `dark-border` tokens. It follows the same hierarchy, spacing, and document semantic-color system as light appearance. Quick language and appearance menus sit together in the top bar and on the sign-in page. Scrollbar gutters are stable on page, sidebar and long-lived form scrollers; compact overlays, horizontal document scrollers and hidden layers do not reserve a gutter.

The document editor inherits the application paper color, including the empty writing area. Settings and quick controls share the same current language, appearance and time-zone values.


### Document management

Workspace document rows use a dedicated leading grip and a trailing three-dot popover with Open document and Move to trash. Both list controls reveal on row hover, keyboard focus, dragging or an open menu; touch devices retain visible controls. Their reserved cells preserve text alignment. Sorting shares the space-list pointer adapter, including Escape cancellation, edge auto-scroll, and one midpoint drop marker. A modal confirmation explains that trash preserves the content and attachments and gives Cancel the initial focus. The space menu opens Trash on desktop and mobile. Trash lists retained documents with Restore buttons. Controls inherit light/dark surface and focus tokens.

The sidebar header, navigation, and space switcher share equal outer insets. The logo mark, navigation icons, captions, and space avatar align on one column. Row highlights extend evenly into the space on either side, with equal insets for the icon and the trailing action. Drag a document link to reorder. The translucent three-dot action floats above the trailing edge when the row is hovered or focused or its menu is open. Long titles truncate before the visible button while the row keeps its width. Touch devices keep the action visible and can reorder with its Move up and Move down commands. Every document has a persistent space position, so editing does not change the list order before or after manual sorting.


### Selection toolbars and menus

Selection hosts share button groups and order: drag, clipboard, inline formatting and colors, alignment, then structural actions. Color and alignment use split buttons with a mouse: the primary action can be clicked alone, and the arrow opens its anchored menu. With a coarse pointer, each becomes a single menu button and the toolbar wraps its groups. Toolbar buttons and command rows use a 44px minimum touch target without enlarging their icons.

Atomic block selections keep cut/copy/paste in the shared clipboard group, with Delete and More actions in the trailing action group. Duplication stays inside More, alongside the existing structural actions. A multi-object selection offers range deletion without single-block actions. Destructive controls inherit the readable semantic error color in either theme.

More keeps the selection toolbar mounted and anchors the shared block action menu to its own three-dot button. It never reveals a block handle. Escape closes the menu and returns keyboard focus to the More button without dismissing the object selection.

### Toasts

One named notification region sits at the application root. Compact icon-and-text notices use the shared panel surface, boundary and shadow, with a dedicated close button. Stable IDs replace repeated messages; at most three notices stack at the center of the viewport, 24px from the top on desktop or 12px above the bottom safe area on mobile. Icons, message text and close controls are vertically centered. New notices settle from an 8px upward offset over 220ms, and exits fade with a shorter 140ms transition before removal. Reduced motion uses a short fade without translation. Optional feedback expires after four seconds, pausing on hover or keyboard focus. Appearance never steals focus; focused dismissal restores it. Native manual popovers preserve notices through page interaction, while open modal dialogs defer them. Status information remains available outside the toast. See [Toasts](docs/toasts.md).

### Tooltips

The application and editor playground share one tooltip lifecycle. Views use `data-tooltip` with translated plain text; visual hints never rely on native `title`. The first hover or focus reveal waits 500ms, moving between visible hints waits 100ms, and a short close grace period allows hovering the hint itself. Escape closes a hint without moving focus. Activation and editor gestures retire pending and visible hints. Tooltips have independent inverse surface, foreground and shadow tokens: deep gray with white text in light appearance, pale gray with dark text in dark appearance. Their compact shadow omits the menu outline. They follow their trigger through CSS anchors and preserve authored accessible names and descriptions. See [Global tooltips](docs/tooltips.md).

### Editor affordances and tables

Block handles open menus on click and use a shared tooltip explaining the action. The `handle-gap` token (6px) bridges a visible handle to its block for hover retention; crossing that gap alone never reveals a handle. An open menu or selection toolbar owns a shared hover lock, preventing unrelated hover controls from taking over. Row and column selectors remain visible for the table that owns the active selection or menu.

Code block handles align with the toolbar above the code and appear from both the toolbar and the code body. Inline links open their destination in a separate tab; dragging over the text selects it. A link panel on hover or focus shows the destination and offers editing and removal. The selection toolbar highlights its link control whenever the selection overlaps linked text.

Tables use the same document spacing and typography inside and outside cells. Row and column selectors use 75% opaque backgrounds that remain distinct from header fills. Cell selection handles are 12px square with 1px insets. Insertion controls have 15px square hit areas and reveal 20px buttons. Selected rectangles use a shared outer boundary without doubled internal selection borders. Selection tools follow the resulting area: cells, complete rows, complete columns or the whole table.

Editor command menus open beside the caret or trigger and fit within the viewport. Background scrolling pauses while a menu is open. CSS anchors keep handles, toolbars and table guides tied to their owning elements while scrolling. Floating roots stay free of transforms so anchored children retain their coordinate space. Feedback and reveal timings live in the sidecar. Reduced-motion preferences remove spatial movement.

### Images

Image blocks show local pixels immediately while upload progress appears as an overlay. Completion replaces the local URL without changing the reserved image geometry. Hover reveals a download control; opening the image uses the modal viewer with a separate dark stage. Atomic image selection preserves the image pixels and shares the object-selection toolbar with dividers.

## Do's and Don'ts

### Do:
- **Do** preserve the platform font stack and English/Chinese language and appearance menus.
- **Do** show visible keyboard focus and distinguish hover, selection, loading, and errors.
- **Do** keep document names as links in a semantic table and reading blocks as text paragraphs.
- **Do** retain a visible workspace back link when mobile navigation replaces the sidebar.
- **Do** use shared overlay tokens for menus and action panels, and independent inverse tokens for tooltips.
- **Do** keep document spacing consistent across the root, quotes and table cells.

### Don't:
- **Don't** add controls for capabilities the application does not implement.
- **Don't** replace the outlined SVG icon family with text glyphs.
- **Don't** use muted metadata styling for document body text.
- **Don't** recreate selection controls or reorder their button groups per toolbar.
- **Don't** let hidden editor controls change document layout or reveal a handle solely from its hover-retention gap.

Compact menu, space-switcher and picker scroll containers use automatic gutters and thin native scrollbars. They do not reserve an empty slot on the right when content fits; native overlay scrollbars remain available according to platform preferences. Page, sidebar and long-lived form scroll areas retain stable gutters. Code headers and source surfaces share one semantic background and border palette in both appearances.
