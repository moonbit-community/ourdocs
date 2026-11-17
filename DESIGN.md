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
typography:
  body:
    fontFamily: '-apple-system, BlinkMacSystemFont, Segoe UI, PingFang SC, Microsoft YaHei, sans-serif'
    fontSize: '14px'
    fontWeight: 400
    lineHeight: 1.5
  reading:
    fontSize: '16px'
    fontWeight: 400
    lineHeight: 1.9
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
rounded:
  small: '4px'
  control: '6px'
spacing:
  compact: '8px'
  control: '12px'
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
---

# Design System: Ourdocs

## Overview

**Creative North Star: "Shared knowledge, quietly organized"**

Ourdocs follows the user-selected Feishu Docs direction: light utility surfaces, precise gray chrome, blue interaction states, and a calm reading area. The workspace favors compact navigation and scanning; the reader gives document text more room. Platform UI typography supports English and Chinese.

**Key Characteristics:**
- White content surfaces and pale gray navigation.
- Compact utilities and metadata, spacious reading text.
- Blue identifies actions and selection; borders organize surfaces.
- Responsive navigation preserves a route back from the reader.

## Colors

### Primary

Action Blue (`accent`) marks primary controls, links on hover, document icons, and selected navigation. Its darker hover companion supplies feedback; pale selection blue fills active navigation and icon tiles.

**The Action Blue Rule.** Use blue for actionable elements and selected locations; keep ordinary prose in the text neutral.

### Neutral

Ink (`text`) carries headings and content. Slate (`muted`) carries descriptions, metadata, and placeholders. White (`paper`) is the content surface; pale gray (`sidebar`) separates navigation. The border neutral divides tables, headers, and account areas. The purple workspace avatar is an identity accent, not a second action color.

Error red (`error`) appears with a pale red banner and an alert icon. Failure messages remain readable as text rather than relying on color alone.

## Typography

Use the platform UI stack in `body`, including the existing Chinese fallbacks. Code samples use the platform monospace stack. There is no separate display family.

Compact utility text (10–14px) supports section labels (15px), workspace titles, and reader titles. Reading paragraphs use the `reading` role with a maximum measure of 72ch. Workspace and reader titles both reduce to 27px on mobile; paragraph leading reduces slightly to 1.85.

**The Operate and Read Rule.** Keep workspace utilities compact and document paragraphs spacious.

## Layout

The desktop application uses a 248px sticky sidebar and a 64px top bar. Workspace content has a maximum width of 1400px; the centered reader has a maximum width of 760px.

At 1100px, content gutters tighten. At 800px, the sidebar narrows to 204px, owner metadata hides, and sign-in becomes a single centered form without the introductory panel. At 600px, navigation becomes a compact horizontal header, the top bar becomes 54px tall, and the table hides date and arrow columns. The reader retains its workspace back link.

Desktop sign-in uses an introduction and preview illustration beside a form capped at 380px. Preserve the same controls and language switch when the layout collapses.

## Elevation & Depth

Application structure is flat: white content, gray navigation, subtle hover fills, and thin borders. The sign-in illustration alone uses a faint soft paper shadow.

**The Quiet Surface Rule.** Use tonal separation and thin borders for application structure. Reserve the soft shadow for the sign-in illustration.

## Shapes

Controls and navigation use softly rounded rectangles (`control`); language and text buttons use the smaller corner token. Identity avatars may be circular or softly rounded squares. Icons share an outlined 24×24 SVG coordinate system with rounded caps and joins; rendered dimensions vary by context.

## Components

### Buttons

Primary buttons use Action Blue, white text, and medium label weight. Hover darkens the fill. Text buttons use blue text with a pale selected hover fill; icon buttons use neutral text and a gray hover fill. Busy buttons are disabled, use a waiting cursor, and reduce opacity.

### Inputs / Fields

Fields use white fill, a thin gray stroke, the control corner, and readable muted placeholders. Hover strengthens the stroke; focus changes the border to blue. Labels remain above their fields. Buttons, links, and inputs share a visible blue keyboard outline with an offset.

### Navigation

Rows combine outlined icons and compact labels. Selection changes both text and fill; document names truncate in the sidebar. The language switch uses a stronger blue active label and exposes its pressed state. Icon-only sign-out retains an accessible name.

### Document List and Reader

The list is a semantic table with linked titles, muted summaries and metadata, thin row dividers, and a pale row hover state. The title link carries the action. The document page uses a centered article with wrapping titles, compact metadata and spacious prose. Its authenticated editor adds a quiet save-status row, explicit save/retry action and a shared wrapping formatting toolbar before the body. Saving, unsaved and saved states use muted status text; recoverable failures use the existing error treatment. See [Document editor](docs/document-editor.md) for the surface contract.

### Feedback

Errors use a text banner and alert icon. Empty states use an icon, heading, and explanation. Loading combines a status message and spinner. Reduced-motion preferences disable animation and transitions.

## Do's and Don'ts

### Do:
- **Do** preserve the platform font stack and English/Chinese language switch.
- **Do** show visible keyboard focus and distinguish hover, selection, loading, and errors.
- **Do** keep document names as links in a semantic table and reading blocks as text paragraphs.
- **Do** retain a visible workspace back link when mobile navigation replaces the sidebar.

### Don't:
- **Don't** add controls for capabilities the application does not implement.
- **Don't** replace the outlined SVG icon family with text glyphs.
- **Don't** use muted metadata styling for document body text.


### Space switcher

The space identity is one button with a 34px letter avatar, the current space name, and a small chevron. Following the supplied FlowUs reference, its popup uses a white surface, a 12px radius, and a soft offset shadow to separate it from the editor. This is an intentional overlay exception to the otherwise flat application chrome. Space rows are 62px tall with a small dedicated grip, avatar, name, secondary personal/shared label, and a trailing current-space check. Actions follow below dividers; no subscription controls are shown.

Avatars derive a stable pastel color from the space ID: blue (`#dce8fb` / `#344f81`), green (`#d6edde` / `#35604e`), amber (`#fae8b8` / `#725522`), rose (`#f6dce5` / `#754855`), violet (`#e4defa` / `#514783`), or teal (`#d7edf1` / `#3a606b`). These colors identify spaces; blue remains the action color. Use 14px names, 12px secondary labels, 7px avatar corners and 8px trigger corners. The popup width is 320px, capped by viewport width, and its list scrolls independently.

Dragging uses a pointer-captured grip, a midpoint-based insertion line, and a single move on release. Grips appear only while their own space row is hovered, focused, or being dragged, with visible grips on touch devices. Their reserved slot keeps row alignment stable. The order belongs to the signed-in account and saves on the server. Arrow keys on a focused grip provide the same ordering action, Escape cancels a drag, and save failures restore the prior order. Keyed rows preserve DOM identity and focus; motion respects reduced-motion preferences.


### Personal and space settings

Settings extend the existing Operate interface with a 1040px maximum page, a compact route-based section row, and a 680px content column. Fields cap at 480px. Profile photos use an 80px round preview (64px on mobile), an explicit upload/confirm action, and a remove action. Language and time zone use the same anchored popover picker as the quick controls; the time-zone picker adds search. Appearance presents three labeled miniatures for light, dark, and system modes. Security and membership actions use explicit labels, bounded form feedback, and inline confirmation for leaving/removing collaborators.

Dark appearance uses slate surfaces (`#22262d` content, `#191c22` sidebar), light ink (`#e5e6e8`), muted ink (`#aeb4bf`), blue actions (`#95b8ff`), and borders (`#3b414b`). It follows the same hierarchy, spacing, and document semantic-color system as light appearance. Quick language and appearance menus sit together in the top bar and on the sign-in page. Scrollbar gutters are stable on vertical content lists; horizontal document scrollers and hidden layers do not reserve a gutter.

The document editor inherits the application paper color. Floating editor toolbars, menus, and color panels share independent overlay tokens: a white surface in light appearance and `#2b3039` in dark appearance. The dark overlay has a `#565d68` one-pixel outer edge and a soft downward shadow. Positioning wrappers remain transparent so the visible toolbar alone owns its surface and boundary.


### Document management

Document rows use a dedicated leading grip and a trailing three-dot popover with Open document and Move to trash. Sidebar rows share the same controls, revealed on hover or keyboard focus. Sorting shares the space-list pointer adapter, including keyboard arrows, Escape cancellation, edge auto-scroll, and one midpoint drop marker. A quiet inline confirmation explains that trash preserves the content and attachments. The space Trash lists retained documents with Restore buttons, and is reachable in both desktop sidebar and mobile workspace footer. Controls inherit light/dark surface and focus tokens.

Sidebar titles and their three-dot action share one full-width highlight surface. The action uses no layout width until the row is hovered or focused, or its menu opens; touch devices keep the action visible. Its own hover tint remains distinct from the row highlight in both themes. Every document has a persistent space position, so editing does not change the list order before or after manual sorting.
