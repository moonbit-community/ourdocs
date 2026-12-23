///|
/// An isolated multiline field for plain text and inline mentions.
pub fn mention_field(
  id : String,
  document : @core.Document,
  limit : Int32,
  field : @rabbita.Val[(String, String, Bool)],
  selection_labels : @rabbita.Val[(String, String)],
  attrs : () -> @html.Attrs,
  on_change : @rabbita.Emit[@core.Document],
) -> (
  @rabbita.Val[@html.Html],
  @rabbita.Val[@collab.View],
  () -> @core.Snapshot,
  @rabbita.Emit[Array[@core.Command]],
) {
  let session = @collab.Session::new(client_id=1UL, initial=document).unwrap()
  let (state, emit) = @rabbita.create_state_with_input(
    input=field,
    init=(_, _) => (session.view(), @rabbita.none),
    update=(previous, field, msg, _) => {
      match msg {
        Group(commands) if !field.2 => {
          session.dispatch_group(commands)
          sync_bridge(id, wire(session.view()))
          reveal_caret(id)
        }
        _ => ()
      }
      let next = session.view()
      let change = if previous.snapshot.document != next.snapshot.document {
        on_change(next.snapshot.document)
      } else {
        @rabbita.none
      }
      (
        next,
        @rabbita.batch([
          change,
          @cmd.custom_cmd(_ => notify_view_update(id), kind=@cmd.after_render),
        ]),
      )
    },
    subscriptions=(state, _, emit) => {
      @sub.custom_sub(
        "blocks:\{id}",
        Local,
        InputBinding(
          id,
          session,
          wire(state),
          emit,
          (_, _) => None,
          None,
          _ => None,
          None,
          Some(limit),
          false,
        ),
        @sub.SubLoader(load_binding),
      )
    },
  )
  let view = state.view3(field, selection_labels, (
    state,
    field,
    selection_labels,
  ) => {
    let (label, placeholder, read_only) = field
    @html.div(
      class="blocks-editor",
      [
        @html.div(
          id~,
          class="blocks-surface blocks-mention-field",
          attrs=attrs()
            .role("textbox")
            .tabindex(0)
            .aria_label(label)
            .aria_multiline("true")
            .aria_readonly(read_only.to_string())
            .attribute("aria-placeholder", placeholder)
            .data_set("placeholder", placeholder)
            .data_set(
              "empty",
              state.snapshot.document.plain_text().is_empty().to_string(),
            )
            .data_set("blocks-editor", id)
            .contenteditable(
              if native_input_context() && !read_only {
                "plaintext-only"
              } else {
                "false"
              },
            ),
          state.snapshot.document
          .leaves()
          .map(leaf => {
            @html.div(
              attrs=@html.Attrs::build().data_set("block-id", leaf.id),
              if leaf.text.is_empty() {
                [@html.br()]
              } else {
                render_runs(leaf.runs, [])
              },
            )
          }),
        ),
        @html.div(
          class="blocks-caret",
          attrs=@html.Attrs::build()
            .hidden(true)
            .data_set("blocks-caret", id)
            .aria_hidden("true"),
          @html.nothing,
        ),
        ..[("start", selection_labels.0), ("end", selection_labels.1)].map(pair => {
          let (kind, label) = pair
          @html.button(
            type_="button",
            class="blocks-selection-handle",
            attrs=@html.Attrs::build()
              .hidden(true)
              .data_set("selection-handle", kind)
              .aria_label(label),
            @html.nothing,
          )
        }),
      ],
    )
  })
  (
    view,
    state,
    () => session.view().snapshot,
    emit.map(commands => Group(commands)),
  )
}
