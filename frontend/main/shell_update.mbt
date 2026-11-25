///|
#derive(Eq)
struct ShellUpdate {
  installing : String
  available : Bool
  failed : Bool
  busy : Bool
  force : Bool
  resetting : Bool
  ticks : Int32
  error : String
}

///|
enum ShellUpdateMsg {
  CheckShellUpdate
  RefreshShell(Bool)
  ForceRefreshFinished(Bool)
}

///|
let shell_install_notice = "shell:update-installing"

///|
extern "js" fn shell_update_installing() -> String =
  #|() => window[Symbol.for('ourdocs.shell-update')]?.installing || ''

///|
extern "js" fn shell_update_available() -> Bool =
  #|() => !!window[Symbol.for('ourdocs.shell-update')]?.ready

///|
extern "js" fn shell_update_failed() -> Bool =
  #|() => !!window[Symbol.for('ourdocs.shell-update')]?.failed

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
extern "js" fn force_refresh_shell(
  can_reload : () -> Bool,
) -> @js.Promise[Bool] =
  #|async canReload => {
  #|  const state = window[Symbol.for('ourdocs.shell-update')];
  #|  if (!state?.failed || state.resetting || !canReload()) return false;
  #|  state.resetting = true;
  #|  try {
  #|    const response = await fetch('/shell.json?__ourdocs_shell=1', {cache:'no-store',signal:AbortSignal.timeout(8000)});
  #|    if (!response.ok) return false;
  #|    const manifest = await response.json();
  #|    if (manifest.version !== 3 || !/^[a-f0-9]{64}$/.test(manifest.build) || !canReload()) return false;
  #|    const registration = await navigator.serviceWorker.getRegistration('/');
  #|    const workers = [registration?.active, registration?.waiting, registration?.installing];
  #|    const ours = workers.some(worker => worker && new URL(worker.scriptURL).pathname === '/offline-worker.js');
  #|    if (!canReload()) return false;
  #|    if (registration?.scope === location.origin + '/' && ours) await registration.unregister();
  #|    const names = await caches.keys();
  #|    await Promise.all(names.filter(name => name === 'ourdocs-shell-routing-v1' ||
  #|      /^ourdocs-shell-v3-[a-f0-9]{64}$|^ourdocs-shell-v[12]-(?:[a-f0-9]{64}){5,6}$/.test(name)).map(name => caches.delete(name)));
  #|    if (!canReload()) return false;
  #|    const destination = new URL(location.href);
  #|    destination.searchParams.set('__ourdocs_shell', crypto.randomUUID());
  #|    location.replace(destination.href);
  #|    return true;
  #|  } catch { return false; }
  #|  finally { state.resetting = false; }
  #|}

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
  let (state, emit) = @rabbita.create_state_with_input(
    input=language,
    init=(_, _) => {
      (
        {
          installing: "",
          available: false,
          failed: false,
          busy: false,
          force: false,
          resetting: false,
          ticks: 0,
          error: "",
        },
        @rabbita.none,
      )
    },
    update=(state : ShellUpdate, language, message, emit) => {
      match message {
        RefreshShell(_) if state.busy => (state, @rabbita.none)
        RefreshShell(force) =>
          if shell_composing() {
            ({ ..state, error: "update.composing", }, @rabbita.none)
          } else {
            (
              { ..state, busy: true, force, ticks: 0, error: "", },
              @cmd.custom_cmd(_ => save_for_shell_update()),
            )
          }
        ForceRefreshFinished(ok) =>
          (
            {
              ..state,
              busy: ok,
              resetting: ok,
              error: if ok {
                ""
              } else {
                "update.forceFailed"
              },
            },
            @rabbita.none,
          )
        CheckShellUpdate => {
          let next = {
            ..state,
            installing: shell_update_installing(),
            available: shell_update_available(),
            failed: shell_update_failed(),
          }
          let notice = if next.installing == state.installing {
            @rabbita.none
          } else if next.installing.is_empty() {
            @toast.dismiss(shell_install_notice)
          } else {
            @toast.show(
              shell_install_notice,
              @i18n.text(language, "update.installing"),
            )
          }
          if !state.busy || state.resetting {
            return (next, notice)
          }
          if shell_composing() {
            return (
              { ..next, busy: false, error: "update.composing", },
              @rabbita.none,
            )
          }
          if state.ticks >= 2 && !has_unsaved() {
            if state.force && next.failed {
              return (
                { ..next, resetting: true, },
                @rabbita.perform(ok => emit(ForceRefreshFinished(ok)), () => {
                  force_refresh_shell(() => !has_unsaved() && !shell_composing()).wait() catch {
                    _ => false
                  }
                }),
              )
            }
            if next.available {
              return (
                { ..next, busy: false, },
                @cmd.custom_cmd(_ => reload_saved_shell() |> ignore),
              )
            }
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
    subscriptions=(_, _, emit) => @sub.every(250, emit(CheckShellUpdate)),
  )
  state.view2(language, (state, language) => {
    if !state.available && !state.failed && !state.busy {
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
            } else if state.available {
              "update.ready"
            } else {
              "update.failed"
            },
          ),
        ),
        button(
          class="text-button",
          disabled=state.busy,
          on_click=emit(RefreshShell(!state.available)),
          @i18n.text(
            language,
            if state.available {
              "update.refresh"
            } else {
              "update.forceRefresh"
            },
          ),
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
