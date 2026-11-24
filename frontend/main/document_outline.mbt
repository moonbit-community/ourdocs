///|
#derive(Eq)
priv struct OutlineHeading {
  id : String
  level : Int32
  label : String
  children : Array[OutlineHeading]
}

///|
fn outline_headings(document : @core.Document) -> Array[OutlineHeading] {
  let headings = []
  let parents : Array[OutlineHeading] = []
  for leaf in document.leaves() {
    guard leaf.kind is Heading(level) else { continue }
    let label = leaf.text.replace_all(old="\u2028", new=" ").trim().to_owned()
    while parents.last() is Some(parent) && parent.level >= level {
      parents.pop() |> ignore
    }
    // An unnamed heading still ends the preceding section at this level.
    guard !label.is_empty() else { continue }
    let heading = { id: leaf.id, level, label, children: [], }
    if parents.last() is Some(parent) {
      parent.children.push(heading)
    } else {
      headings.push(heading)
    }
    parents.push(heading)
  }
  headings
}

///|
fn jump_to_heading(
  editor : @browser.Editor,
  folded : Set[String],
  outline : String,
  heading : String,
) -> @cmd.Cmd {
  let document = (editor.read)().document
  let commands = folded
    .iter()
    .filter_map(parent => {
      let section = document.heading_section(parent)
      guard section.length() > 1 else { return None }
      let content : @core.Document = { blocks: section[1:].to_owned(), }
      if content.block(heading) is Some(_) {
        Some((editor.set_heading_fold)((parent, false)))
      } else {
        None
      }
    })
    .to_array()
  commands.push(
    @cmd.custom_cmd(
      _ => {
        if reveal_outline_heading(editor.id, heading) {
          close_document_outline(outline, false) |> ignore
        }
      },
      kind=@cmd.after_render,
    ),
  )
  @rabbita.batch(commands)
}

///|
extern "js" fn reveal_outline_heading(editor : String, block : String) -> Bool =
  #|(editor, block) => {
  #|  const surface = document.getElementById(editor);
  #|  const heading = surface?.querySelector(`:is(h1,h2,h3,h4)[data-block-id="${CSS.escape(block)}"]`);
  #|  if (!heading || heading.closest('[hidden]')) return false;
  #|  heading.tabIndex = -1;
  #|  heading.scrollIntoView({ block: 'start', inline: 'nearest', behavior: 'instant' });
  #|  heading.focus({ preventScroll: true });
  #|  return true;
  #|}

///|
extern "js" fn outline_popover_supported() -> Bool =
  #|() => 'popover' in HTMLElement.prototype

///|
extern "js" fn close_document_outline(outline : String, restore : Bool) -> Bool =
  #|(outline, restore) => {
  #|  const panel = document.getElementById(outline);
  #|  if (!panel) return false;
  #|  const parent = panel.parentElement;
  #|  if (parent instanceof HTMLDetailsElement) {
  #|    if (!parent.open) return false;
  #|    parent.open = false;
  #|  } else {
  #|    if (!panel.matches(':popover-open')) return false;
  #|    panel.hidePopover();
  #|  }
  #|  if (restore) document.getElementById(outline + '-trigger')?.focus({ preventScroll: true });
  #|  return true;
  #|}

///|
fn outline_list(
  headings : Array[OutlineHeading],
  jump : (String) -> @cmd.Cmd,
) -> @html.Html {
  let items : Map[String, @html.Html] = Map([])
  for heading in headings {
    items[heading.id] = @html.li([
      button(
        class="document-outline-item",
        type_="button",
        attrs=Attrs::build().on_click(_ => jump(heading.id)),
        heading.label,
      ),
      if heading.children.is_empty() {
        nothing
      } else {
        outline_list(heading.children, jump)
      },
    ])
  }
  @html.ol(class="document-outline-list", items)
}

///|
fn document_outline_component(
  editor : @browser.Editor,
  language : @rabbita.Val[String],
) -> @rabbita.Val[@html.Html] {
  let id = editor.id + "-outline"
  let trigger_id = id + "-trigger"
  let native_popover = outline_popover_supported()
  let headings = editor.state
    .map(view => view.snapshot.document)
    .map(outline_headings)
  headings.view3(editor.folded_headings, language, (headings, folded, language) => {
    let label = @i18n.text(language, "outline.title")
    let heading_id = id + "-heading"
    let close = @i18n.text(language, "outline.close")
    let panel_attrs = Attrs::build().aria_labelledby(heading_id)
    let panel = nav(
      id~,
      class="document-outline-panel",
      attrs=if native_popover {
        panel_attrs.popover("auto")
      } else {
        panel_attrs
      },
      [
        header(class="document-outline-header", [
          h2(id=heading_id, label),
          button(
            class="icon-button document-outline-close",
            type_="button",
            on_click=@cmd.custom_cmd(_ => {
              close_document_outline(id, true) |> ignore
            }),
            attrs=Attrs::build().aria_label(close).data_set("tooltip", close),
            icon("close"),
          ),
        ]),
        if headings.is_empty() {
          p(
            class="document-outline-empty",
            @i18n.text(language, "outline.empty"),
          )
        } else {
          div(
            class="document-outline-body",
            outline_list(headings, heading => {
              jump_to_heading(editor, folded, id, heading)
            }),
          )
        },
      ],
    )
    let trigger_attrs = Attrs::build()
      .aria_controls(id)
      .aria_label(label)
      .data_set("tooltip", label)
    if native_popover {
      div(class="document-outline", [
        button(
          id=trigger_id,
          class="icon-button document-outline-trigger",
          type_="button",
          attrs=trigger_attrs.attribute("popovertarget", id),
          icon("outline"),
        ),
        panel,
      ])
    } else {
      @html.details(
        class="document-outline",
        attrs=Attrs::build().on_keydown(event => {
          if event.key() == "Escape" && close_document_outline(id, true) {
            event.prevent_default()
            event.stop_propagation()
          }
          @cmd.none
        }),
        [
          @html.summary(
            id=trigger_id,
            class="icon-button document-outline-trigger",
            attrs=trigger_attrs,
            icon("outline"),
          ),
          panel,
        ],
      )
    }
  })
}
