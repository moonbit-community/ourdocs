///|
#derive(Eq)
pub(all) struct HeadingFoldLabels {
  collapse : String
  expand : String
}

///|
pub extend HeadingFoldLabels with Eq::{equal, not_equal}

///|
#derive(Eq)
priv struct HeadingFolds {
  collapsed : Set[String]
  labels : HeadingFoldLabels
}

///|
fn heading_fold_button(
  id : String,
  collapsed : Bool,
  labels : HeadingFoldLabels,
  composing : Bool,
  emit : @rabbita.Emit[Msg],
) -> @html.Html {
  let label = if collapsed { labels.expand } else { labels.collapse }
  @html.button(
    type_="button",
    class="blocks-heading-toggle",
    on_click=emit(SetHeadingFold(id, !collapsed)),
    attrs=@html.Attrs::build()
      .contenteditable("false")
      .data_set("heading-toggle", id)
      .data_set("tooltip", label)
      .aria_label(label)
      .aria_disabled(composing.to_string())
      .aria_expanded((!collapsed).to_string()),
    @html.nothing,
  )
}

///|
fn set_heading_fold(
  session : @collab.Session,
  folded : Set[String],
  id : String,
  collapsed : Bool,
) -> Set[String] {
  if folded.contains(id) == collapsed {
    return folded
  }
  let view = session.view()
  let { document, selection, .. } = view.snapshot
  let section = document.heading_section(id)
  if view.composing || section.length() < 2 {
    return folded
  }
  let next = folded.copy()
  if !collapsed {
    next.remove(id)
    return next
  }
  next.insert(id)
  let body : @core.Document = { blocks: section[1:].to_owned(), }
  if body.block(selection.anchor.block) is Some(_) ||
    body.block(selection.focus.block) is Some(_) {
    let blocks : @core.Document = { blocks: [section[0]], }
    let end = document.offset_of({
      block: id,
      offset: blocks.leaves()[0].text.length(),
    })
    session.dispatch(Select(end, end))
  }
  next
}

///|
fn visible_selection(
  folded : Set[String],
  snapshot : @core.Snapshot,
) -> Set[String] {
  let { document, selection, .. } = snapshot
  Set::from_array(
    folded
    .iter()
    .filter(id => {
      let section = document.heading_section(id)
      if section.length() < 2 {
        return false
      }
      let body : @core.Document = { blocks: section[1:].to_owned(), }
      body.block(selection.anchor.block) is None &&
      body.block(selection.focus.block) is None
    })
    .to_array(),
  )
}
