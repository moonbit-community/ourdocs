///|
/// Slash commands form a local input session. Existing text, focus, undo and
/// remote updates never create a session by moving a caret into a prefix.
fn slash_input(
  surface : Surface,
  event : @browser.InputEvent,
  snapshot : @core.Snapshot,
) -> Surface {
  if event.kind == "focus" || event.kind == "blur" {
    return surface
  }
  if event.kind == "select" {
    return match surface {
      Slash(_, _, _, end) if event.anchor == end && event.focus == end =>
        surface
      Slash(_, _, _, _) => Closed
      _ => surface
    }
  }
  let candidate = slash_state(snapshot)
  if surface is Slash(block, _, _, _) {
    if ["text", "replace", "backspace", "delete-forward"].contains(event.kind) {
      return match candidate {
        Slash(id, _, _, _) if id == block => candidate
        _ => Closed
      }
    }
    return Closed
  }
  if event.kind == "text" &&
    event.text.has_prefix("/") &&
    event.anchor == event.focus {
    if candidate is Slash(_, _, start, _) && event.start == start {
      return candidate
    }
  }
  if surface is Selection &&
    snapshot.selection.anchor == snapshot.selection.focus {
    Closed
  } else {
    surface
  }
}

///|
/// The menu closes before a native dialog takes focus. The remaining trigger
/// text stays literal until an explicit new input session starts.
fn choose_image(
  editor : @browser.Editor,
  state : Chrome,
  snapshot : @core.Snapshot,
  placement : @browser.ImagePlacement,
) -> (Chrome, @rabbita.Cmd) {
  (
    {
      ..state,
      surface: Closed,
      dismissed: selection_key(snapshot),
      menu: @menu.State::new(),
    },
    @cmd.custom_cmd(
      scheduler => scheduler.add((editor.choose_image)(placement)),
      kind=@cmd.after_render,
    ),
  )
}
