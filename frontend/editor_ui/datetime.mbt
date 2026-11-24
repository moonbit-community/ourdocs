///|
/// Project the current instant once to seed the native calendar fields.
extern "js" fn current_calendar_fields() -> FixedArray[String] =
  #|() => {
  #| const zone = window[Symbol.for('ourdocs.timezone')];
  #| const format = new Intl.DateTimeFormat('en', {
  #|   timeZone: zone && zone !== 'system' ? zone : undefined,
  #|   calendar: 'gregory', numberingSystem: 'latn', hourCycle: 'h23',
  #|   year: 'numeric', month: '2-digit', day: '2-digit',
  #|   hour: '2-digit', minute: '2-digit',
  #| });
  #| const parts = Object.fromEntries(format.formatToParts().map(part => [part.type, part.value]));
  #| return [`${parts.year}-${parts.month}-${parts.day}`, `${parts.hour}:${parts.minute}`];
  #|}

///|
fn datetime_popover(
  id : String,
  state : Chrome,
  include_date : Bool,
  language : String,
  emit : @rabbita.Emit[ChromeMsg],
) -> @html.Html {
  let title = @i18n.text(
    language,
    if include_date {
      "editor.insertDate"
    } else {
      "editor.insertTime"
    },
  )
  let title_id = id + "-datetime-title"
  let date_id = id + "-inline-date"
  let time_id = id + "-inline-time"
  @html.div(
    class="editor-floating editor-link-popover editor-datetime-popover",
    attrs=panel_attrs("link").role("dialog").aria_labelledby(title_id),
    [
      @html.div(class="editor-link-heading", [
        @html.span(attrs=@html.Attrs::build().id(title_id), title),
        @html.button(
          type_="button",
          class="editor-tool",
          on_click=emit(Close),
          attrs=@html.Attrs::build().aria_label(
            @i18n.text(language, "editor.close"),
          ),
          glyph("close"),
        ),
      ]),
      @html.form(
        on_submit=emit(Action("apply-datetime")),
        attrs=@html.Attrs::build().aria_labelledby(title_id),
        [
          if include_date {
            @html.div(class="editor-inline-field", [
              @html.label(
                for_=date_id,
                @i18n.text(language, "editor.dateField"),
              ),
              @html.input(
                input_type=Date,
                id=date_id,
                name="date",
                value=state.date_value,
                required=true,
                on_input=emit.map(value => DateValue(value)),
                attrs=@html.Attrs::build().data_set("inline-focus", "true"),
              ),
            ])
          } else {
            @html.nothing
          },
          @html.div(class="editor-inline-field", [
            @html.label(
              for_=time_id,
              @i18n.text(
                language,
                if include_date {
                  "editor.optionalTimeField"
                } else {
                  "editor.timeField"
                },
              ),
            ),
            @html.input(
              input_type=Time,
              id=time_id,
              name="time",
              value=state.time_value,
              required=!include_date,
              on_input=emit.map(value => TimeValue(value)),
              attrs=@html.Attrs::build().data_set(
                "inline-focus",
                (!include_date).to_string(),
              ),
            ),
          ]),
          @html.div(class="editor-link-actions", [
            @html.button(
              class="editor-link-apply",
              type_="submit",
              @i18n.text(language, "editor.insertElements"),
            ),
          ]),
        ],
      ),
    ],
  )
}
