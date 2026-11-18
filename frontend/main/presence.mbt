///|
fn presence_view(
  saved : LiveView,
  language : String,
  self_id : Int32,
) -> @html.Html {
  let members : Array[@sync.Member] = []
  let counts : Map[String, Int32] = Map([])
  let mut self_user = ""
  for entry in saved.members {
    if entry.peer_id == self_id {
      self_user = entry.user_id
    }
    if counts.contains(entry.user_id) {
      counts[entry.user_id] = counts[entry.user_id] + 1
    } else {
      members.push(entry)
      counts[entry.user_id] = 1
    }
  }
  div(
    class="document-presence",
    attrs=Attrs::build()
      .role("group")
      .aria_label(@i18n.text(language, "presence.label")),
    [
      span(
        class="presence-summary",
        attrs=Attrs::build()
          .role("status")
          .data_set("presence-count", members.length().to_string()),
        if saved.connection == "offline" {
          @i18n.text(language, "presence.offline")
        } else if members.is_empty() {
          @i18n.text(language, "presence.connecting")
        } else {
          @i18n.text(language, "presence.count", count=members.length())
        },
      ),
      div(
        class="presence-members",
        members
        .iter()
        .take(5)
        .map(entry => {
          let windows = counts[entry.user_id]
          let label = if entry.user_id == self_user {
            @i18n.text(language, "presence.you", params={ "name": entry.name })
          } else {
            entry.name
          }
          let description = @i18n.text(
            language,
            "presence.windows",
            params={ "name": label },
            count=windows,
          )
          span(
            class="presence-person presence-color-\{entry.color}",
            attrs=Attrs::build()
              .data_set("tooltip", description)
              .data_set("presence-user", entry.user_id)
              .data_set("presence-windows", windows.to_string()),
            [
              span(
                class="presence-avatar",
                attrs=Attrs::build().aria_hidden("true"),
                entry.name
                .iter()
                .next()
                .map(ch => ch.to_string())
                .unwrap_or("?"),
              ),
              span(class="presence-name", label),
              if windows > 1 {
                span(class="presence-windows", windows.to_string())
              } else {
                nothing
              },
            ],
          )
        })
        .to_array(),
      ),
      if members.length() > 5 {
        span(
          class="presence-more",
          @i18n.text(language, "presence.more", count=members.length() - 5),
        )
      } else {
        nothing
      },
    ],
  )
}
