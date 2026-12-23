///|
using @html {
  div,
  span,
  p,
  h1,
  h2,
  a,
  button,
  input,
  label,
  form,
  header,
  footer,
  aside,
  nav,
  main_,
  article,
  section,
  table,
  thead,
  tbody,
  tr,
  th,
  td,
  text,
  nothing,
  type Attrs,
}

///|
fn icon(name : String) -> @html.Html {
  let d = match name {
    "search" => "M15.25 15.25 19 19 M17 11a6 6 0 1 1-12 0 6 6 0 0 1 12 0"
    "document" =>
      "M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z M14 2v6h6 M8 13h8 M8 17h5"
    "bell" =>
      "M18 8a6 6 0 0 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9M10 21a2 2 0 0 0 4 0"
    "pin" => "m16 3 5 5-3 1-4 4v4l-1 1-7-7 1-1h4l4-4 1-3ZM9 15l-6 6"
    "history" => "M3 12a9 9 0 1 1 3 6.7M3 12V5m0 7h7m2-5v5l3 2"
    "home" => "m3 10 9-7 9 7 M5 9v11h14V9 M9 20v-7h6v7"
    "folder" =>
      "M3 7V5a2 2 0 0 1 2-2h5l2 3h7a2 2 0 0 1 2 2v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7z"
    "folder-open" =>
      "M3 19V5a2 2 0 0 1 2-2h5l2 3h6a2 2 0 0 1 2 2v2 M3 19l2.6-7.6A2 2 0 0 1 7.5 10h13.2a1.2 1.2 0 0 1 1.1 1.6l-2.6 8A2 2 0 0 1 17.3 21H5a2 2 0 0 1-2-2Z"
    "folder-plus" =>
      "M3 7V5a2 2 0 0 1 2-2h5l2 3h7a2 2 0 0 1 2 2v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7z M9 13h6 M12 10v6"
    "arrow" => "m9 5 7 7-7 7"
    "previous" => "m15 5-7 7 7 7"
    "arrow-up" => "M12 19V5 M5 12l7-7 7 7"
    "arrow-down" => "M12 5v14 M5 12l7 7 7-7"
    "sort-ascending" => "M4 6h9 M4 11h7 M4 16h5 M17 6v13m-4-4 4 4 4-4"
    "upload" => "M12 16V3m-5 5 5-5 5 5M4 16v4h16v-4"
    "download" => "M12 3v13m-5-5 5 5 5-5M4 16v4h16v-4"
    "chevron-down" => "m6 9 6 6 6-6"
    "check" => "m5 12 4 4L19 6"
    "pencil" => "m16 3 5 5-12 12-6 1 1-6L16 3z M14 5l5 5"
    "cloud" => "M7 18a5 5 0 0 1-1-10 7 7 0 0 1 13 2 4 4 0 0 1-1 8H7"
    "cloud-off" =>
      "m3 3 18 18 M7 18a5 5 0 0 1-2-9 M9 5a7 7 0 0 1 10 5 4 4 0 0 1 2 6 M10 18h5"
    "sync" =>
      "M20 8a8 8 0 0 0-14-3L3 8 M3 3v5h5 M4 16a8 8 0 0 0 14 3l3-3 M16 16h5v5"
    "sidebar-collapse" =>
      "M5 4h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2 M9 4v16 M16 9l-3 3 3 3"
    "sidebar-expand" =>
      "M5 4h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2 M9 4v16 M13 9l3 3-3 3"
    "plus" => "M12 5v14 M5 12h14"
    "users" =>
      "M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2 M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8 M22 21v-2a4 4 0 0 0-3-3.87 M16 3.13a4 4 0 0 1 0 7.75"
    "sun" =>
      "M12 8a4 4 0 1 0 0 8 4 4 0 0 0 0-8 M12 2v2 M12 20v2 M2 12h2 M20 12h2 M5 5l1.5 1.5 M17.5 17.5 19 19 M5 19l1.5-1.5 M17.5 6.5 19 5"
    "moon" => "M20.5 13A8.5 8.5 0 0 1 11 3.5 8.5 8.5 0 1 0 20.5 13z"
    "monitor" => "M3 4h18v13H3z M8 21h8 M12 17v4"
    "more" => "M5 12h.01 M12 12h.01 M19 12h.01"
    "menu" => "M4 6h16 M4 12h16 M4 18h16"
    "trash" => "M3 6h18 M8 6V3h8v3 M5 6l1 15h12l1-15 M10 10v7 M14 10v7"
    "settings" =>
      "M12 8a4 4 0 1 0 0 8 4 4 0 0 0 0-8 M9 3h6l1 3 3 1 2 5-2 5-3 1-1 3H9l-1-3-3-1-2-5 2-5 3-1z"
    "grip" => "M8 5h.01 M16 5h.01 M8 12h.01 M16 12h.01 M8 19h.01 M16 19h.01"
    "close" => "m6 6 12 12 M18 6 6 18"
    "outline" => "M4 5h16 M8 12h12 M12 19h8"
    "share" =>
      "M21 5a3 3 0 1 1-6 0 3 3 0 1 1 6 0 M9 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0 M21 19a3 3 0 1 1-6 0 3 3 0 1 1 6 0 M8.6 10.5l6.8-4 M8.6 13.5l6.8 4"
    "comment" =>
      "M5 4h14a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H9l-5 4v-4a2 2 0 0 1-1-2V6a2 2 0 0 1 2-2Z M8 9h8 M8 13h5"
    "zoom-in" => "M4 11h14 M11 4v14"
    "zoom-out" => "M4 12h16"
    "fit" => "M8 3H3v5 M16 3h5v5 M21 16v5h-5 M8 21H3v-5 M8 8h8v8H8z"
    "fit-width" => "M3 5v14 M21 5v14 M7 12h10 M10 9l-3 3 3 3 M14 9l3 3-3 3"
    "back" => "m12 5-7 7 7 7 M5 12h15"
    "lock" => "M7 11V7a5 5 0 0 1 10 0v4 M5 11h14v10H5z M12 15v2"
    "logout" => "M9 5H4v14h5 M13 8l4 4-4 4 M8 12h13"
    "globe" =>
      "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0 M3 12h18 M12 3c5 5 5 13 0 18 M12 3c-5 5-5 13 0 18"
    _ => "M12 8v5 M12 17h.01 M12 3 2 21h20z"
  }
  span(
    class="icon",
    attrs=Attrs::build().aria_hidden("true"),
    @svg.svg(
      width=20,
      height=20,
      view_box="0 0 24 24",
      attrs=@svg.Attrs::build()
        .fill("none")
        .stroke("currentColor")
        .stroke_width("1.6")
        .stroke_linecap("round")
        .stroke_linejoin("round"),
      [@svg.path(d~)],
    ),
  )
}

///|
fn brand() -> @html.Html {
  a(class="brand", href="/", [
    span(class="brand-mark", icon("document")),
    span("ourdocs"),
  ])
}

///|
fn error_banner(language : String, error : String) -> @html.Html {
  if error.is_empty() {
    nothing
  } else {
    div(class="error-banner", attrs=Attrs::build().role("alert"), [
      icon("alert"),
      p(@i18n.text(language, "error.\{error}")),
    ])
  }
}

///|
fn loading_view(language : String, full_page : Bool) -> @html.Html {
  let status = div(class="loading-state", attrs=Attrs::build().role("status"), [
    span(class="spinner", nothing),
    p(@i18n.text(language, "loading.workspace")),
  ])
  if full_page {
    div(class="loading-page", [brand(), status])
  } else {
    status
  }
}

///|
fn failure_view(
  language : String,
  error : String,
  retry : @rabbita.Cmd,
) -> @html.Html {
  div(class="empty-state failure-state", [
    icon("alert"),
    h1(@i18n.text(language, "error.title")),
    p(@i18n.text(language, "error.\{error}")),
    a(
      class="primary-button",
      href="/",
      @i18n.text(language, "navigation.backToWorkspace"),
    ),
    button(
      class="text-button",
      on_click=retry,
      @i18n.text(language, "action.retry"),
    ),
  ])
}
