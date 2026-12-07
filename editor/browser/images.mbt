///|
#derive(Eq)
pub(all) struct ImageDisplay {
  url : String
  status : String
  width : Int32
  height : Int32
  progress : Int32
  downloading : Bool
}

///|
#derive(Eq)
pub(all) struct ImageLabels {
  loading : String
  uploading : String
  processing : String
  failed : String
  retry : String
  view : String
  download : String
}

///|
pub fn ImageDisplay::empty() -> ImageDisplay {
  {
    url: "",
    status: "loading",
    width: 0,
    height: 0,
    downloading: false,
    progress: -1,
  }
}

///|
fn render_image(
  id : String,
  attrs : @core.ImageAttributes,
  sources : Map[String, ImageDisplay],
  labels : ImageLabels,
  action : (String, String) -> @rabbita.Cmd,
  attributes : @html.Attrs,
) -> @html.Html {
  let display = sources
    .get("block:" + id + ":" + attrs.attachment_id)
    .unwrap_or_else(() => {
      sources.get(attrs.attachment_id).unwrap_or(ImageDisplay::empty())
    })
  let dimensions = if display.width > 0 && display.height > 0 {
    Some((display.width, display.height))
  } else {
    attrs.dimensions
    .filter(size => size.valid())
    .map(size => (size.width, size.height))
  }
  let attributes = attributes
    .data_set("block-id", id)
    .data_set("block-atomic", "image")
    .data_set("image-attachment", attrs.attachment_id)
    .data_set("image-hidpi", attrs.is_hi_dpi().to_string())
    .data_set(
      "image-alignment",
      if attrs.block_alignment() is Center {
        "center"
      } else {
        "left"
      },
    )
    .data_set("image-status", display.status)
    .data_set("image-preview", display.url.has_prefix("blob:").to_string())
    .aria_busy(
      ["uploading", "processing", "loading"]
      .contains(display.status)
      .to_string(),
    )
    .data_set("image-sized", (dimensions is Some(_)).to_string())
    .contenteditable("false")
    .style("width", attrs.width_percent.to_string() + "%")
  let attributes = match dimensions {
    Some((width, height)) =>
      attributes
      .style("--blocks-image-natural-width", "\{width}px")
      .style("--blocks-image-ratio", "\{width} / \{height}")
    None => attributes
  }
  @html.div(class="blocks-image", attrs=attributes, [
    @html.div(
      class="blocks-image-media",
      if display.url.is_empty() {
        @html.nothing
      } else {
        @html.img(
          src=display.url,
          alt=attrs.alt,
          width=display.width,
          height=display.height,
          loading="lazy",
          decoding="async",
          attrs=@html.Attrs::build()
            .draggable("false")
            .data_set("image-source", attrs.attachment_id),
        )
      },
    ),
    if display.url.is_empty() && display.status != "failed" {
      @html.div(
        class="blocks-image-placeholder",
        @html.span(
          attrs=@html.Attrs::build().role("status"),
          match display.status {
            "uploading" => labels.uploading
            "processing" => labels.processing
            _ => labels.loading
          },
        ),
      )
    } else {
      @html.nothing
    },
    if !display.url.is_empty() &&
      (
        ["uploading", "processing"].contains(display.status) ||
        (display.status == "loading" && display.url.has_prefix("blob:"))
      ) {
      @html.div(class="blocks-image-transfer", [
        @html.span(
          attrs=@html.Attrs::build().role("status"),
          if display.status == "uploading" {
            labels.uploading +
            (if display.progress >= 0 {
              " " + display.progress.to_string() + "%"
            } else {
              ""
            })
          } else {
            labels.processing
          },
        ),
        @html.div(
          class="blocks-image-progress",
          attrs=(if display.progress >= 0 {
              @html.Attrs::build().attribute(
                "aria-valuenow",
                display.progress.to_string(),
              )
            } else {
              @html.Attrs::build()
            })
            .role("progressbar")
            .aria_label(labels.uploading)
            .attribute("aria-valuemin", "0")
            .attribute("aria-valuemax", "100")
            .style(
              "--image-upload-progress",
              if display.progress >= 0 {
                display.progress.to_string() + "%"
              } else {
                "30%"
              },
            ),
          @html.span(@html.nothing),
        ),
      ])
    } else {
      @html.nothing
    },
    if display.status == "failed" {
      @html.div(class="blocks-image-error", [
        @html.span(attrs=@html.Attrs::build().role("status"), labels.failed),
        @html.button(
          class="blocks-image-retry",
          on_click=action(id, "retry"),
          labels.retry,
        ),
      ])
    } else {
      @html.nothing
    },
    if !display.url.is_empty() {
      @html.div(class="blocks-image-actions", [
        @html.button(
          type_="button",
          class="blocks-image-view",
          on_click=action(id, "view"),
          attrs=@html.Attrs::build()
            .data_set("image-view", id)
            .aria_label(labels.view)
            .title(labels.view),
          image_action_icon("M8 3H3v5m13-5h5v5M3 16v5h5m13-5v5h-5"),
        ),
        @html.button(
          type_="button",
          class="blocks-image-download",
          disabled=display.downloading || display.status != "ready",
          on_click=action(id, "download"),
          attrs=@html.Attrs::build()
            .data_set("image-download", id)
            .aria_label(labels.download)
            .title(labels.download)
            .aria_busy(display.downloading.to_string()),
          image_action_icon("M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4"),
        ),
      ])
    } else {
      @html.nothing
    },
  ])
}

///|
fn image_action_icon(path : String) -> @html.Html {
  @html.span(
    attrs=@html.Attrs::build().aria_hidden("true"),
    @svg.svg(
      view_box="0 0 24 24",
      width=18,
      height=18,
      attrs=@svg.Attrs::build()
        .fill("none")
        .stroke("currentColor")
        .stroke_width("1.75")
        .stroke_linecap("round")
        .stroke_linejoin("round"),
      [@svg.path(d=path)],
    ),
  )
}

///|
pub extend ImageDisplay with Eq::{equal, not_equal}

///|
pub extend ImageLabels with Eq::{equal, not_equal}
