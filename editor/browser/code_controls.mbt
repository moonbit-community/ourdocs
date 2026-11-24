///|
#derive(Eq)
pub(all) struct CodeCopyLabels {
  copied : String
  failed : String
}

///|
pub extend CodeCopyLabels with Eq::{equal, not_equal}

///|
/// Inputs to the host's optional code-copy control.
pub(all) struct CodeCopyButton {
  block : String
  label : String
  source : () -> String?
  feedback : CodeCopyLabels
}

///|
#derive(Eq)
priv enum CopyStatus {
  Pending
  Copied
  Failed
}

///|
#derive(Eq)
priv struct CopyState {
  status : CopyStatus
  request : Int32
}

///|
#derive(Eq)
priv struct CodeControls {
  states : Map[String, CopyState]
  next : Int32
}

///|
priv enum CodeControlMsg {
  CopyCode(String)
  CopiedCode(String, Int32, Bool)
  ClearCopy(String, Int32)
}

///|
fn code_controls(
  session : @collab.Session,
) -> (@rabbita.Val[CodeControls], @rabbita.Emit[CodeControlMsg]) {
  @rabbita.create_state_with_init(
    init=_ => ({ states: Map([]), next: 0, }, @rabbita.none),
    update=(state, msg, emit) => {
      let view = session.view()
      let code = view.snapshot.document
        .leaves()
        .filter(leaf => leaf.kind.is_code())
      let ids = Set::from_array(code.map(leaf => leaf.id))
      let states = state.states.filter((id, _) => ids.contains(id))
      let state = { ..state, states, }
      match msg {
        CopyCode(id) => {
          if states
            .get(id)
            .map(value => value.status == Pending)
            .unwrap_or(false) {
            return (state, @rabbita.none)
          }
          guard code.iter().find_first(leaf => leaf.id == id) is Some(leaf) else {
            return (state, @rabbita.none)
          }
          let request = state.next + 1
          states[id] = { status: Pending, request, }
          (
            { ..state, next: request, },
            @cmd.custom_cmd(scheduler => {
              copy_text(leaf.text, ok => {
                scheduler.add(emit(CopiedCode(id, request, ok)))
              })
            }),
          )
        }
        CopiedCode(id, request, ok) => {
          guard states.get(id) is Some(value) && value.request == request else {
            return (state, @rabbita.none)
          }
          states[id] = { status: if ok { Copied } else { Failed }, request, }
          (state, @cmd.delay(emit(ClearCopy(id, request)), 2400))
        }
        ClearCopy(id, request) => {
          if states
            .get(id)
            .map(value => value.request == request)
            .unwrap_or(false) {
            states.remove(id) |> ignore
          }
          (state, @rabbita.none)
        }
      }
    },
  )
}

///|
fn code_copy_icon(status : CopyStatus?) -> @html.Html {
  let path = match status {
    Some(Copied) => "m5 12 4 4L19 6"
    Some(Failed) => "M12 4v9 M12 19h.01"
    _ => "M9 9h11v11H9z M5 15H3V3h12v2"
  }
  @html.span(
    attrs=@html.Attrs::build().aria_hidden("true"),
    @svg.svg(
      view_box="0 0 24 24",
      width=18,
      height=18,
      attrs=@svg.Attrs::build()
        .fill("none")
        .stroke("currentColor")
        .stroke_width("1.6")
        .stroke_linecap("round")
        .stroke_linejoin("round"),
      [@svg.path(d=path)],
    ),
  )
}

///|
fn builtin_code_copy_view(
  block : String,
  label : String,
  feedback : CodeCopyLabels,
  state : CodeControls,
  emit : @rabbita.Emit[CodeControlMsg],
) -> (@html.Html, @html.Html) {
  let status = state.states.get(block).map(value => value.status)
  let button = @html.button(
    type_="button",
    class="blocks-code-icon-button",
    disabled=status is Some(Pending),
    attrs=@html.Attrs::build()
      .data_set("copy-code", block)
      .data_set(
        "copy-status",
        match status {
          Some(Pending) => "pending"
          Some(Copied) => "copied"
          Some(Failed) => "failed"
          None => "idle"
        },
      )
      .aria_label(label)
      .data_set(
        "tooltip",
        match status {
          Some(Copied) => feedback.copied
          Some(Failed) => feedback.failed
          _ => label
        },
      ),
    on_click=emit(CopyCode(block)),
    code_copy_icon(status),
  )
  let result = match status {
    Some(Copied) =>
      @html.span(
        class="blocks-code-copy-feedback",
        attrs=@html.Attrs::build().role("status"),
        feedback.copied,
      )
    Some(Failed) =>
      @html.span(
        class="blocks-code-copy-feedback",
        attrs=@html.Attrs::build().role("alert"),
        feedback.failed,
      )
    _ => @html.nothing
  }
  (button, result)
}

///|
fn code_file_icon(language : String) -> @html.Html {
  let detail = match language {
    "moonbit" => "M13.9 17.5a3.1 3.1 0 0 1-3.2-4.3 3.1 3.1 0 1 0 3.2 4.3Z"
    "javascript" => "M10.5 12.5v4a1.5 1.5 0 0 1-3 0"
    "typescript" => "M8 13h7m-3.5 0v5"
    "json" => "M10 12H9v2l-1.5 1L9 16v2h1m4-6h1v2l1.5 1L15 16v2h-1"
    "python" =>
      "M8 14v-1a1 1 0 0 1 1-1h4v3H9a1 1 0 0 0-1 1v1m8-2v1a1 1 0 0 1-1 1h-4v-2"
    "bash" => "m8 13 2 2-2 2m4 0h4"
    _ => "M8 13h8m-8 4h5"
  }
  @html.span(
    class="blocks-code-file-icon",
    attrs=@html.Attrs::build()
      .aria_hidden("true")
      .data_set("code-file-icon", language),
    @svg.svg(
      view_box="0 0 24 24",
      width=18,
      height=18,
      attrs=@svg.Attrs::build()
        .fill("none")
        .stroke("currentColor")
        .stroke_width("1.6")
        .stroke_linecap("round")
        .stroke_linejoin("round"),
      [@svg.path(d="M5 3h9l5 5v13H5z M14 3v5h5"), @svg.path(d=detail)],
    ),
  )
}

///|
pub fn code_settings_icon() -> @html.Html {
  @html.span(
    attrs=@html.Attrs::build().aria_hidden("true"),
    @svg.svg(
      view_box="0 0 24 24",
      width=18,
      height=18,
      attrs=@svg.Attrs::build()
        .fill("none")
        .stroke("currentColor")
        .stroke_width("1.6")
        .stroke_linecap("round")
        .stroke_linejoin("round"),
      [
        @svg.path(d="M4 7h16m-16 5h16m-16 5h16"),
        @svg.path(
          d="M9 7a2 2 0 1 0 0 .01Zm7 5a2 2 0 1 0 0 .01ZM10 17a2 2 0 1 0 0 .01Z",
          attrs=@svg.Attrs::build().fill("var(--blocks-code-background)"),
        ),
      ],
    ),
  )
}

///|
fn code_filename_field(
  id : String,
  filename : String,
  label : String,
  read_only : Bool,
  rename : @rabbita.Emit[String],
) -> @html.Html {
  if read_only {
    return @html.span(class="blocks-code-filename", filename)
  }
  @html.input(
    input_type=Text,
    class="blocks-code-filename",
    value=filename,
    auto_complete="off",
    maxlength=255,
    on_change=rename,
    attrs=@html.Attrs::build()
      .aria_label(label)
      .data_set("code-filename", id)
      .attribute("spellcheck", "false")
      .on_keydown(event => {
        if !event.is_composing() && event.key() == "Enter" {
          event.prevent_default()
          if event.target().to_html_input_element() is Some(input) {
            input.blur()
          }
        }
        @rabbita.none
      }),
  )
}
