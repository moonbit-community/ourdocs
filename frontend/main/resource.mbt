///|
enum ResourceMsg[T] {
  Modify((T) -> T)
  Refresh
  Resolved(Response)
}

///|
fn[T : Eq + @json.FromJson] resource_component(
  path : String,
  expired : @rabbita.Cmd,
  loaded~ : (T) -> @rabbita.Cmd = _ => @rabbita.none,
) -> (@rabbita.Val[LoadState[T]], @rabbita.Emit[ResourceMsg[T]]) {
  @rabbita.create_state_with_init(
    init=emit => {
      (
        Pending,
        request(
          path,
          "GET",
          Json::null(),
          emit.map(response => Resolved(response)),
        ),
      )
    },
    update=(state, msg, emit) => {
      match msg {
        Modify(f) =>
          (
            match state {
              Ready(data) => Ready(f(data))
              _ => state
            },
            @rabbita.none,
          )
        Refresh =>
          (
            Pending,
            request(
              path,
              "GET",
              Json::null(),
              emit.map(response => Resolved(response)),
            ),
          )
        Resolved(response) =>
          if response.status == 401 {
            (Unavailable("session"), expired)
          } else if response.status != 200 {
            (Unavailable(response_error(response)), @rabbita.none)
          } else {
            try {
              let data : T = @json.from_json(response.data)
              (Ready(data), loaded(data))
            } catch {
              _ => (Unavailable("server"), @rabbita.none)
            }
          }
      }
    },
  )
}
