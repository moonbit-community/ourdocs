///|
/// Local presentation state never enters the document, CRDT, or undo history.
#derive(Eq)
struct ImageViewer {
  block : String
  attachment : String
  width : Double
  height : Double
  viewport_width : Double
  viewport_height : Double
  zoom : Double
  x : Double
  y : Double
  fit : Bool
  loaded : String
  failed : Bool
}

///|
fn ImageViewer::empty() -> ImageViewer {
  {
    block: "",
    attachment: "",
    width: 1,
    height: 1,
    viewport_width: 1,
    viewport_height: 1,
    zoom: 1,
    x: 0,
    y: 0,
    fit: false,
    loaded: "",
    failed: false,
  }
}

///|
fn ImageViewer::fit_zoom(self : ImageViewer) -> Double {
  (self.viewport_width / self.width)
  .min(self.viewport_height / self.height)
  .min(1)
}

///|
fn ImageViewer::constrain(self : ImageViewer) -> ImageViewer {
  let zoom = if self.fit {
    self.fit_zoom()
  } else {
    self.zoom.max(self.fit_zoom().min(0.1)).min(8)
  }
  let limit_x = ((self.width * zoom - self.viewport_width) / 2).max(0)
  let limit_y = ((self.height * zoom - self.viewport_height) / 2).max(0)
  {
    ..self,
    zoom,
    x: self.x.max(-limit_x).min(limit_x),
    y: self.y.max(-limit_y).min(limit_y),
  }
}

///|
fn ImageViewer::zoom_at(
  self : ImageViewer,
  zoom : Double,
  x : Double,
  y : Double,
) -> ImageViewer {
  let next = { ..self, fit: false, zoom, }.constrain()
  let ratio = next.zoom / self.zoom
  { ..next, x: x - (x - self.x) * ratio, y: y - (y - self.y) * ratio, }.constrain()
}

///|
#derive(@json.FromJson)
struct ViewerInput {
  kind : String
  x : Double
  y : Double
  width : Double
  height : Double
  value : Double
  source : String
}

///|
fn Images::viewer_items(self : Images) -> Array[@core.Leaf] {
  self.session.view().snapshot.document
  .leaves()
  .filter(leaf => leaf.kind is Image(_))
}

///|
/// A renewed URL serves the viewer without invalidating already decoded blocks.
fn Images::viewer_display(self : Images) -> @browser.ImageDisplay {
  self.sources
  .get(self.viewer.attachment)
  .filter(display => !display.url.is_empty())
  .unwrap_or_else(() => {
    self.image_display(self.viewer.block, self.viewer.attachment)
  })
}

///|
fn Images::open_viewer(self : Images, block : String) -> Unit {
  guard !self.session.view().composing &&
    self.session.view().snapshot.document.block(block)
    is Some(Text(_, Image(attrs), _)) else {
    return
  }
  let display = self.image_display(block, attrs.attachment_id)
  if display.url.is_empty() &&
    @core.is_clipboard_attachment_id(self.document_id, attrs.attachment_id) {
    return
  }
  let dimensions = attrs.dimensions
  self.viewer = {
    ..ImageViewer::empty(),
    block,
    attachment: attrs.attachment_id,
    width: if display.width > 0 {
      display.width.to_double()
    } else {
      dimensions.map(size => size.width.to_double()).unwrap_or(1)
    },
    height: if display.height > 0 {
      display.height.to_double()
    } else {
      dimensions.map(size => size.height.to_double()).unwrap_or(1)
    },
    viewport_width: self.viewer.viewport_width,
    viewport_height: self.viewer.viewport_height,
  }.constrain()
}

///|
fn Images::close_viewer(self : Images) -> Unit {
  self.viewer = {
    ..ImageViewer::empty(),
    viewport_width: self.viewer.viewport_width,
    viewport_height: self.viewer.viewport_height,
  }
}

///|
fn Images::viewer_input(
  self : Images,
  input : ViewerInput,
  emit : @rabbita.Emit[ImageMsg],
) -> @rabbita.Cmd {
  let state = self.viewer
  if input.kind == "close" {
    self.close_viewer()
    return @rabbita.none
  }
  if input.kind == "size" && input.width > 0 && input.height > 0 {
    self.viewer = {
      ..state,
      viewport_width: input.width,
      viewport_height: input.height,
    }.constrain()
    return @rabbita.none
  }
  if state.block.is_empty() {
    return @rabbita.none
  }
  match input.kind {
    "previous" | "next" => {
      let items = self.viewer_items()
      if items.search_by(item => item.id == state.block) is Some(index) {
        let next = index + (if input.kind == "previous" { -1 } else { 1 })
        if next >= 0 && next < items.length() {
          self.open_viewer(items[next].id)
        }
      }
      self.tick(emit)
    }
    "fit" => {
      self.viewer = { ..state, fit: true, x: 0, y: 0, }.constrain()
      @rabbita.none
    }
    "actual" => {
      self.viewer = { ..state, fit: false, zoom: 1, x: 0, y: 0, }.constrain()
      @rabbita.none
    }
    "zoom-in" | "zoom-out" | "wheel" | "toggle" => {
      let zoom = match input.kind {
        "zoom-in" => state.zoom * 1.25
        "zoom-out" => state.zoom / 1.25
        "wheel" => state.zoom * (1 - input.value.max(-120).min(120) / 500)
        _ =>
          if state.zoom > state.fit_zoom() + 0.001 {
            state.fit_zoom()
          } else {
            1.0.max(state.zoom * 2)
          }
      }
      self.viewer = state.zoom_at(zoom, input.x, input.y)
      @rabbita.none
    }
    "pan" => {
      self.viewer = { ..state, x: state.x + input.x, y: state.y + input.y, }.constrain()
      @rabbita.none
    }
    "load" if input.source == self.viewer_display().url &&
      input.width > 0 &&
      input.height > 0 => {
      self.viewer = {
        ..state,
        loaded: input.source,
        failed: false,
        width: input.width,
        height: input.height,
      }.constrain()
      @rabbita.none
    }
    "error" if input.source == self.viewer_display().url => {
      self.viewer = { ..state, failed: true, }
      @rabbita.none
    }
    "retry" => {
      self.viewer = { ..state, failed: false, loaded: "", }
      self.entry(state.attachment).next_request = 0
      @rabbita.batch([
        if self.image_display(state.block, state.attachment).status == "ready" {
          self.tick(emit)
        } else {
          self.update(ImageEvent(state.attachment, state.block, "retry"), emit)
        },
        @cmd.custom_cmd(
          _ => retry_viewer_image(self.viewer_id),
          kind=@cmd.after_render,
        ),
      ])
    }
    _ => @rabbita.none
  }
}

///|
fn viewer_button(
  language : String,
  name : String,
  glyph : String,
  action : String,
  disabled~ : Bool = false,
  autofocus~ : Bool = false,
) -> @html.Html {
  button(
    class="image-viewer-button",
    type_="button",
    disabled~,
    autofocus~,
    attrs=Attrs::build()
      .data_set("viewer-action", action)
      .aria_label(@i18n.text(language, "image.viewer." + name))
      .data_set("tooltip", @i18n.text(language, "image.viewer." + name)),
    icon(glyph),
  )
}

///|
fn Images::viewer_view(
  self : Images,
  language : String,
  close : @rabbita.Cmd,
) -> @html.Html {
  let state = self.viewer
  let items = self.viewer_items()
  let index = items.search_by(item => item.id == state.block).unwrap_or(0)
  let attrs = self.session.view().snapshot.document
    .block(state.block)
    .bind(block => {
      match block {
        Text(_, Image(attrs), _) => Some(attrs)
        _ => None
      }
    })
  let display = self.viewer_display()
  let failed = state.failed ||
    (display.status == "failed" && state.loaded != display.url)
  let ready = !display.url.is_empty() && state.loaded == display.url && !failed
  let alt = attrs
    .map(attrs => attrs.alt)
    .filter(value => !value.is_empty())
    .unwrap_or(@i18n.text(language, "image.viewer.title"))
  @modal.view(
    self.viewer_id,
    class="image-viewer",
    attrs=Attrs::build()
      .aria_label(@i18n.text(language, "image.viewer.title"))
      .data_set("image-viewer", state.block)
      .data_set("viewer-failed", failed.to_string())
      .data_set("viewer-ready", ready.to_string()),
    on_close=close,
    light_dismiss=true,
    [
      header(class="image-viewer-header", [
        div(class="image-viewer-description", [
          span(class="image-viewer-title", attrs=Attrs::build().title(alt), alt),
          span(
            class="image-viewer-count",
            attrs=Attrs::build().aria_live("polite"),
            @i18n.text(language, "image.viewer.count", params={
              "index": (index + 1).to_string(),
              "total": items.length().to_string(),
            }),
          ),
        ]),
        viewer_button(language, "close", "close", "close", autofocus=true),
      ]),
      div(
        class="image-viewer-stage",
        attrs=Attrs::build()
          .data_set("viewer-stage", "")
          .data_set(
            "can-pan",
            (state.width * state.zoom > state.viewport_width + 1 ||
            state.height * state.zoom > state.viewport_height + 1).to_string(),
          ),
        [
          if display.url.is_empty() {
            nothing
          } else {
            @html.img(
              src=display.url,
              alt~,
              decoding="async",
              class="image-viewer-image",
              attrs=Attrs::build()
                .data_set("viewer-image", state.attachment)
                .draggable("false")
                .style("width", "\{state.width}px")
                .style("height", "\{state.height}px")
                .style(
                  "transform",
                  "translate(-50%, -50%) translate(\{state.x}px, \{state.y}px) scale(\{state.zoom})",
                )
                .style("visibility", if ready { "visible" } else { "hidden" }),
            )
          },
          if ready {
            nothing
          } else {
            div(
              class="image-viewer-status",
              attrs=Attrs::build().role("status"),
              [
                p(
                  @i18n.text(
                    language,
                    if failed {
                      "image.failed"
                    } else {
                      "image.loading"
                    },
                  ),
                ),
                if failed {
                  button(
                    class="image-viewer-retry",
                    attrs=Attrs::build().data_set("viewer-action", "retry"),
                    @i18n.text(language, "action.retry"),
                  )
                } else {
                  nothing
                },
              ],
            )
          },
        ],
      ),
      footer(class="image-viewer-controls", [
        viewer_button(
          language,
          "previous",
          "previous",
          "previous",
          disabled=index <= 0,
        ),
        span(
          class="image-viewer-control-divider",
          attrs=Attrs::build().aria_hidden("true"),
          nothing,
        ),
        viewer_button(
          language,
          "zoomOut",
          "zoom-out",
          "zoom-out",
          disabled=state.zoom <= state.fit_zoom().min(0.1) + 0.001,
        ),
        span(class="image-viewer-percent", "\{(state.zoom * 100).to_int()}%"),
        viewer_button(
          language,
          "zoomIn",
          "zoom-in",
          "zoom-in",
          disabled=state.zoom >= 8,
        ),
        button(
          type_="button",
          class="image-viewer-button",
          attrs=Attrs::build()
            .data_set("viewer-action", "actual")
            .aria_label(@i18n.text(language, "image.viewer.actualSize"))
            .aria_pressed(
              (!state.fit && (state.zoom - 1).abs() < 0.001).to_string(),
            )
            .data_set(
              "tooltip",
              @i18n.text(language, "image.viewer.actualSize"),
            ),
          "1:1",
        ),
        viewer_button(language, "fit", "fit", "fit"),
        span(
          class="image-viewer-control-divider",
          attrs=Attrs::build().aria_hidden("true"),
          nothing,
        ),
        viewer_button(
          language,
          "next",
          "arrow",
          "next",
          disabled=index + 1 >= items.length(),
        ),
      ]),
    ],
  )
}
