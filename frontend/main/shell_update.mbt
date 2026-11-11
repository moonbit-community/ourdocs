///|
#derive(Eq)
struct ShellUpdate {
  available : Bool
  busy : Bool
  ticks : Int32
  error : String
}

///|
enum ShellUpdateMsg {
  CheckShellUpdate
  RefreshShell
}

///|
extern "js" fn shell_update_available() -> Bool =
  #|() => !!window[Symbol.for('ourdocs.shell-update')]?.ready

///|
extern "js" fn shell_composing() -> Bool =
  #|() => !!document[Symbol.for('ourdocs.blocks.input.v1')]?.composing || !!document.querySelector('[data-title-composing="true"]')

///|
extern "js" fn save_for_shell_update() -> Unit =
  #|() => window.dispatchEvent(new Event('ourdocs-save-for-update'))

///|
extern "js" fn reload_saved_shell() -> Bool =
  #|() => {
  #|   const dirty=[...(window[Symbol.for('ourdocs.unsaved')]?.values()||[])].some(Boolean);
  #|   if(dirty||!window[Symbol.for('ourdocs.shell-update')]?.ready||document[Symbol.for('ourdocs.blocks.input.v1')]?.composing||document.querySelector('[data-title-composing="true"]'))return false;
  #|   location.reload();return true;
  #| }

///|
#external
type SaveUpdateListener

///|
extern "js" fn listen_update_save(callback : () -> Unit) -> SaveUpdateListener =
  #|callback => { const abort=new AbortController();window.addEventListener('ourdocs-save-for-update',callback,{signal:abort.signal});return abort; }

///|
extern "js" fn stop_update_save(listener : SaveUpdateListener) -> Unit =
  #|listener => listener.abort()

///|
fn shell_update_component(
  language : @rabbita.Val[String],
) -> @rabbita.Val[@html.Html] {
  let (state, emit) = @rabbita.create_state_with_init(
    init=_ => {
      ({ available: false, busy: false, ticks: 0, error: "", }, @rabbita.none)
    },
    update=(state : ShellUpdate, message, _) => {
      match message {
        RefreshShell =>
          if shell_composing() {
            ({ ..state, error: "update.composing", }, @rabbita.none)
          } else {
            (
              { ..state, busy: true, ticks: 0, error: "", },
              @cmd.custom_cmd(_ => save_for_shell_update()),
            )
          }
        CheckShellUpdate => {
          let next = { ..state, available: shell_update_available(), }
          if !state.busy {
            return (next, @rabbita.none)
          }
          if shell_composing() {
            return (
              { ..next, busy: false, error: "update.composing", },
              @rabbita.none,
            )
          }
          if state.ticks >= 2 && !has_unsaved() && shell_update_available() {
            return (
              { ..next, busy: false, },
              @cmd.custom_cmd(_ => reload_saved_shell() |> ignore),
            )
          }
          if state.ticks >= 60 {
            (
              { ..next, busy: false, error: "update.saveFailed", },
              @rabbita.none,
            )
          } else {
            ({ ..next, ticks: state.ticks + 1, }, @rabbita.none)
          }
        }
      }
    },
    subscriptions=(_, emit) => @sub.every(250, emit(CheckShellUpdate)),
  )
  state.view2(language, (state, language) => {
    if !state.available {
      return nothing
    }
    div(
      class="shell-update",
      attrs=Attrs::build()
        .data_set("shell-update", "")
        .role("status")
        .aria_live("polite"),
      [
        p(
          @i18n.text(
            language,
            if state.busy {
              "update.saving"
            } else {
              "update.ready"
            },
          ),
        ),
        button(
          class="text-button",
          disabled=state.busy,
          on_click=emit(RefreshShell),
          @i18n.text(language, "update.refresh"),
        ),
        if state.error.is_empty() {
          nothing
        } else {
          p(
            class="shell-update-error",
            attrs=Attrs::build().role("alert"),
            @i18n.text(language, state.error),
          )
        },
      ],
    )
  })
}
