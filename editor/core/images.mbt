///|
fn update_image_settings(
  state : State,
  id : String,
  command : Command,
) -> State {
  let document = state.current.document
  guard !state.composing && document.block(id) is Some(Text(_, Image(attrs), _)) else {
    return state
  }
  let (attrs, operation) : (ImageAttributes, Operation) = match command {
    SetImageAlignment(_, alignment) if attrs.block_alignment() != alignment => {
      let alignment_hint = if alignment is Left {
        Some(alignment)
      } else {
        None
      }
      (
        { ..attrs, alignment: alignment_hint, },
        SetImageAlignment(id, alignment),
      )
    }
    ToggleImageHiDpi(_) => {
      let enabled = !attrs.is_hi_dpi()
      let hi_dpi = if enabled { Some(true) } else { None }
      ({ ..attrs, hi_dpi, }, SetImageHiDpi(id, enabled))
    }
    _ => return state
  }
  let document = {
    blocks: set_kind(document.blocks, Set::from_array([id]), Image(attrs)),
  }
  record(state, { ..state.current, document, }, state.next_id, [operation])
}
