///|
fn attachment_opener(dialog : String, block : String) -> String {
  dialog + "-open-" + block
}

///|
fn attachment_size(size : Int32, language : String) -> String {
  let (value, unit) = if size >= 1048576 {
    (size.to_double() / 1048576, "MB")
  } else if size >= 1024 {
    (size.to_double() / 1024, "KB")
  } else {
    (size.to_double(), "B")
  }
  format_attachment_size(value, unit, language)
}

///|
extern "js" fn format_attachment_size(
  value : Double,
  unit : String,
  language : String,
) -> String =
  #|(value, unit, language) => new Intl.NumberFormat(language, {maximumFractionDigits: 1}).format(value) + ' ' + unit

///|
fn attachment_badge(file : @core.AttachmentAttributes) -> @html.Html {
  let extension = @core.attachment_extension(file.filename)
  let kind = if extension == "pdf" {
    "pdf"
  } else {
    @core.office_attachment_kind(file.filename).unwrap_or("file")
  }
  span(
    class="attachment-badge",
    attrs=Attrs::build().data_set("attachment-kind", kind).aria_hidden("true"),
    [
      icon("document"),
      if extension.length() <= 5 && !extension.is_empty() {
        span(extension.to_upper())
      } else {
        nothing
      },
    ],
  )
}

///|
fn attachment_card(
  dialog : String,
  block : String,
  file : @core.AttachmentAttributes,
  language : String,
  emit : @rabbita.Emit[AttachmentMsg],
) -> @html.Html {
  let details = span(class="attachment-details", [
    span(
      class="attachment-filename",
      attrs=Attrs::build().title(file.filename),
      file.filename,
    ),
    span(class="attachment-size", attachment_size(file.size, language)),
  ])
  let download = @i18n.text(language, "attachment.download")
  div(
    class="attachment-card",
    attrs=Attrs::build().data_set("file-attachment", file.attachment_id),
    [
      if @core.attachment_extension(file.filename) == "pdf" ||
        @core.office_attachment_kind(file.filename) is Some(_) {
        button(
          type_="button",
          id=attachment_opener(dialog, block),
          class="attachment-info attachment-open",
          attrs=Attrs::build().aria_haspopup("dialog"),
          on_click=emit(OpenAttachment(block, file, language)),
          [attachment_badge(file), details, icon("arrow")],
        )
      } else {
        div(class="attachment-info", [attachment_badge(file), details])
      },
      button(
        type_="button",
        class="attachment-action",
        attrs=Attrs::build().aria_label(download).title(download),
        on_click=emit(DownloadAttachment(file.attachment_id)),
        icon("download"),
      ),
    ],
  )
}

///|
fn attachment_viewer(
  dialog : String,
  viewer : AttachmentViewer?,
  language : String,
  emit : @rabbita.Emit[AttachmentMsg],
) -> @html.Html {
  let close = @i18n.text(language, "attachment.close")
  let download = @i18n.text(language, "attachment.download")
  let children = match viewer {
    None => []
    Some(viewer) =>
      [
        header(class="attachment-viewer-header", [
          attachment_badge(viewer.file),
          div(class="attachment-details", [
            h2(
              id=dialog + "-title",
              class="attachment-filename",
              attrs=Attrs::build().title(viewer.file.filename),
              viewer.file.filename,
            ),
            span(
              class="attachment-size",
              attachment_size(viewer.file.size, language),
            ),
          ]),
          button(
            type_="button",
            class="attachment-action",
            attrs=Attrs::build().aria_label(download).title(download),
            on_click=emit(DownloadAttachment(viewer.file.attachment_id)),
            icon("download"),
          ),
          button(
            type_="button",
            class="attachment-action",
            attrs=Attrs::build().aria_label(close).title(close).autofocus(true),
            on_click=emit(CloseAttachment),
            icon("close"),
          ),
        ]),
        if @core.attachment_extension(viewer.file.filename) == "pdf" {
          pdf_preview_view(viewer, language, emit)
        } else {
          div(class="attachment-office", [
            div(
              class="attachment-office-stage",
              attrs=Attrs::build()
                .data_set("office-stage", "")
                .data_set(
                  "office-ready",
                  (viewer.status == Some(200)).to_string(),
                ),
              nothing,
            ),
            if viewer.status != Some(200) {
              attachment_preview_status(viewer, language, emit)
            } else {
              nothing
            },
          ])
        },
      ]
  }
  @modal.view(
    dialog,
    children,
    class="attachment-viewer",
    light_dismiss=true,
    attrs=Attrs::build()
      .aria_labelledby(dialog + "-title")
      .data_set("attachment-viewer", ""),
    on_close=emit(CloseAttachment),
  )
}

///|
fn attachment_preview_status(
  viewer : AttachmentViewer,
  language : String,
  emit : @rabbita.Emit[AttachmentMsg],
) -> @html.Html {
  let message = match viewer.status {
    None => "attachment.previewLoading"
    Some(501) => "attachment.previewLegacyUnavailable"
    Some(413) => "attachment.previewTooLarge"
    Some(423) => "attachment.previewPdfPassword"
    _ => "attachment.previewFailed"
  }
  let retry = match viewer.status {
    Some(0 | 408 | 429 | 503) =>
      button(
        type_="button",
        class="secondary-button",
        on_click=emit(OpenAttachment(viewer.block, viewer.file, language)),
        @i18n.text(language, "action.retry"),
      )
    _ => nothing
  }
  div(class="attachment-viewer-status", attrs=Attrs::build().role("status"), [
    p(@i18n.text(language, message)),
    retry,
  ])
}

///|
fn pdf_preview_view(
  viewer : AttachmentViewer,
  language : String,
  emit : @rabbita.Emit[AttachmentMsg],
) -> @html.Html {
  fn control(
    action : String,
    glyph : String,
    label : String,
    disabled : Bool,
  ) -> @html.Html {
    let label = @i18n.text(language, label)
    button(
      type_="button",
      class="attachment-action",
      attrs=Attrs::build().aria_label(label).title(label),
      disabled~,
      on_click=emit(PdfControl(action)),
      icon(glyph),
    )
  }

  div(class="attachment-pdf", [
    if viewer.pdf is Some(pdf) {
      div(class="attachment-pdf-toolbar", [
        control(
          "previous",
          "previous",
          "attachment.previousPage",
          pdf.page <= 1,
        ),
        span(
          class="attachment-pdf-page",
          attrs=Attrs::build().aria_live("polite"),
          @i18n.text(language, "attachment.pageCount", params={
            "index": pdf.page.to_string(),
            "total": pdf.pages.to_string(),
          }),
        ),
        control("next", "arrow", "attachment.nextPage", pdf.page >= pdf.pages),
        control("zoom-out", "zoom-out", "image.viewer.zoomOut", pdf.zoom <= 10),
        control("fit", "fit-width", "attachment.fitWidth", false),
        control("zoom-in", "zoom-in", "image.viewer.zoomIn", pdf.zoom >= 400),
      ])
    } else {
      nothing
    },
    div(class="attachment-pdf-stage", [
      div(
        class="attachment-pdf-scroller",
        attrs=Attrs::build()
          .data_set("pdf-scroll", "")
          .data_set("pdf-ready", (viewer.pdf is Some(_)).to_string())
          .tabindex(0)
          .role("region")
          .aria_label(viewer.file.filename),
        div(class="pdfViewer", nothing),
      ),
      if viewer.pdf is None {
        attachment_preview_status(viewer, language, emit)
      } else {
        nothing
      },
    ]),
  ])
}
