///|
priv enum ViewerMsg {
  Open(String, Bytes)
  Zoom(Int32)
}

///|
fn main {
  @rabbita.new(() => {
    @i18n.set_catalog(@product_locales.catalog())
    let language = viewer_language()
    let (view, _) = @rabbita.create_state_with_init(
      init=emit => {
        (
          (None : @office.SurfaceConfig?),
          @cmd.custom_cmd(
            scheduler => {
              receive_document((name, bytes) => {
                scheduler.add(emit(Open(name, bytes)))
              })
              report_status(100)
            },
            kind=@cmd.after_render,
          ),
        )
      },
      update=(state, msg, emit) => {
        match msg {
          Open(name, bytes) => {
            guard @office.render_document(name, name, bytes) is Ok(rendered) else {
              report_status(422)
              return (state, @rabbita.none)
            }
            let config : @office.SurfaceConfig = {
              surface_id: "office-document",
              kind: Some(rendered.kind),
              document_file: name,
              surface_html: rendered.surface_html,
              zoom: 100,
              query: "",
              prefer_system_fonts: false,
            }
            let paginated = rendered.kind is (Word | PowerPoint)
            (
              Some(config),
              @rabbita.batch([
                @office.interactions_command(config, _ => @rabbita.none),
                @office.visual_command(config),
                @office.fit_width_command(
                  config.surface_id,
                  config.kind,
                  zoom => emit(Zoom(zoom)),
                  enabled=paginated,
                ),
                @office.page_thumbnails_command(
                  config,
                  "office-slides",
                  enabled=rendered.kind is PowerPoint,
                  runtime_url="./page-thumbnails.js",
                ),
                @cmd.custom_cmd(
                  _ => {
                    finish_viewer_mount(
                      @i18n.text(language, "attachment.worksheetSelection"),
                    )
                  },
                  kind=@cmd.after_render,
                ),
              ]),
            )
          }
          Zoom(zoom) => {
            guard state is Some(current) && zoom != current.zoom else {
              return (state, @rabbita.none)
            }
            let updated = { ..current, zoom, }
            (Some(updated), @office.visual_command(updated))
          }
        }
      },
    )
    view.view(config => {
      guard config is Some(config) else { return @html.nothing }
      let surface_class = match config.kind {
        Some(PowerPoint) => "surface-wrap pptx-mode"
        Some(Excel) => "surface-wrap sheet-mode"
        _ => "surface-wrap word-mode"
      }
      @html.div(class="attachment-office-workspace", [
        @html.div(class=surface_class, [
          if config.kind is Some(PowerPoint) {
            @office.render_page_thumbnails(
              "office-slides",
              page_label=@i18n.text(language, "attachment.slide", params={
                "index": "{page}",
              }),
            )
          } else {
            @html.nothing
          },
          @office.render_surface(config),
        ]),
      ])
    })
  }).mount("app")
}

///|
extern "js" fn receive_document(loaded : (String, Bytes) -> Unit) -> Unit =
  #|loaded => {
  #| if (parent === window) return;
  #| const receive = event => {
  #|   const {data} = event;
  #|   if (event.source !== parent || data?.type !== 'ourdocs-office-document' ||
  #|       typeof data.name !== 'string' || !(data.bytes instanceof ArrayBuffer)) return;
  #|   window.removeEventListener('message', receive);
  #|   loaded(data.name, new Uint8Array(data.bytes));
  #| };
  #| window.addEventListener('message', receive);
  #| window.addEventListener('keydown', event => {
  #|   if (event.key === 'Escape' && !event.defaultPrevented) {
  #|     parent.postMessage({type:'ourdocs-office-close'}, '*');
  #|   }
  #| });
  #|}

///|
extern "js" fn report_status(status : Int32) -> Unit =
  #|status => parent.postMessage({type:'ourdocs-office-status', status}, '*')

///|
extern "js" fn finish_viewer_mount(worksheet_hint : String) -> Unit =
  #|hint => {
  #| const value = document.querySelector('.excel-value-box.is-placeholder');
  #| if (value) value.textContent = hint;
  #| parent.postMessage({type:'ourdocs-office-status', status:200}, '*');
  #|}

///|
extern "js" fn viewer_language() -> String =
  #|() => {
  #| const language = new URLSearchParams(location.search).get('lang') || 'en';
  #| document.documentElement.lang = language;
  #| return language;
  #|}
