///|
#derive(Eq)
pub(all) struct ImageDisplay {
  url : String
  status : String
  width : Int32
  height : Int32
}

///|
#derive(Eq)
pub(all) struct ImageLabels {
  loading : String
  uploading : String
  failed : String
  retry : String
}

///|
pub fn ImageDisplay::empty() -> ImageDisplay {
  { url: "", status: "loading", width: 16, height: 9, }
}

///|
fn render_image(
  id : String,
  attrs : @core.ImageAttributes,
  sources : Map[String, ImageDisplay],
  labels : ImageLabels,
  action : (String, String) -> @rabbita.Cmd,
) -> @html.Html {
  let display = sources
    .get("block:" + id + ":" + attrs.attachment_id)
    .unwrap_or_else(() => {
      sources.get(attrs.attachment_id).unwrap_or(ImageDisplay::empty())
    })
  @html.div(
    class="blocks-image",
    attrs=@html.Attrs::build()
      .data_set("block-id", id)
      .data_set("block-atomic", "image")
      .data_set("image-attachment", attrs.attachment_id)
      .data_set("image-status", display.status)
      .contenteditable("false")
      .style("width", attrs.width_percent.to_string() + "%")
      .style("aspect-ratio", "\{display.width} / \{display.height}"),
    [
      if display.url.is_empty() {
        @html.div(class="blocks-image-placeholder", [
          @html.span(
            attrs=@html.Attrs::build().role("status"),
            match display.status {
              "failed" => labels.failed
              "uploading" => labels.uploading
              _ => labels.loading
            },
          ),
          if display.status == "failed" {
            @html.button(
              class="blocks-image-retry",
              on_click=action(id, "retry"),
              labels.retry,
            )
          } else {
            @html.nothing
          },
        ])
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
      if !display.url.is_empty() && display.status == "failed" {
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
    ],
  )
}

///|
pub extend ImageDisplay with Eq::{equal, not_equal}

///|
pub extend ImageLabels with Eq::{equal, not_equal}
