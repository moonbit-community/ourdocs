///|
extern "js" fn calendar_zone() -> String =
  #|() => {
  #| const preferred = window[Symbol.for('ourdocs.timezone')];
  #| try {
  #|   return new Intl.DateTimeFormat('en', {
  #|     timeZone: preferred && preferred !== 'system' ? preferred : undefined,
  #|   }).resolvedOptions().timeZone;
  #| } catch {
  #|   return new Intl.DateTimeFormat('en').resolvedOptions().timeZone;
  #| }
  #|}

///|
/// Reject both skipped and repeated minutes at daylight-saving transitions.
extern "js" fn due_epoch(date : String, time : String, zone : String) -> Double =
  #|(date, time, zone) => {
  #| try {
  #|   if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !/^\d{2}:\d{2}$/.test(time)) return NaN;
  #|   if (globalThis.Temporal?.ZonedDateTime) {
  #|     const zoned = Temporal.ZonedDateTime.from(
  #|       `${date}T${time}[${zone}]`, {disambiguation:'reject'},
  #|     );
  #|     return zoned.epochMilliseconds / 1000;
  #|   }
  #|   // Treat the wall-clock fields as coordinates and test the surrounding
  #|   // offsets by round-tripping them through the named time zone.
  #|   const format = new Intl.DateTimeFormat('en', {
  #|     timeZone:zone, calendar:'iso8601', numberingSystem:'latn', hourCycle:'h23',
  #|     year:'numeric', month:'2-digit', day:'2-digit',
  #|     hour:'2-digit', minute:'2-digit', second:'2-digit',
  #|   });
  #|   const coordinates = (year, month, day, hour, minute, second = 0) => {
  #|     const stamp = new Date(0);
  #|     stamp.setUTCFullYear(year, month - 1, day);
  #|     stamp.setUTCHours(hour, minute, second, 0);
  #|     return stamp.getTime();
  #|   };
  #|   const wall = coordinates(...date.split('-').map(Number), ...time.split(':').map(Number));
  #|   const projected = value => {
  #|     const parts = Object.fromEntries(format.formatToParts(value).map(({type,value})=>[type,Number(value)]));
  #|     return coordinates(parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second);
  #|   };
  #|   const matches = new Set();
  #|   for (const probe of [wall - 86400000, wall, wall + 86400000]) {
  #|     const candidate = wall - (projected(probe) - probe);
  #|     if (projected(candidate) === wall) matches.add(candidate);
  #|   }
  #|   return matches.size === 1 ? matches.values().next().value / 1000 : NaN;
  #| } catch {
  #|   return NaN;
  #| }
  #|}

///|
extern "js" fn wall_date(now : Double, zone : String) -> String =
  #|(now, zone) => {
  #| try {
  #|   const parts = new Intl.DateTimeFormat('en', {
  #|     timeZone:zone, calendar:'iso8601', numberingSystem:'latn',
  #|     year:'numeric', month:'2-digit', day:'2-digit',
  #|   }).formatToParts(now);
  #|   const fields = Object.fromEntries(parts.map(({type,value})=>[type,value]));
  #|   return `${fields.year.padStart(4,'0')}-${fields.month}-${fields.day}`;
  #| } catch {
  #|   return '';
  #| }
  #|}

///|
extern "js" fn calendar_now() -> Double =
  #|() => Date.now()

///|
fn draft_todo_due(state : Chrome) -> @core.TodoDue? {
  let epoch_seconds = if state.time_value.is_empty() {
    None
  } else {
    let epoch = due_epoch(state.date_value, state.time_value, state.due_zone)
    if epoch.is_nan() {
      return None
    }
    Some(epoch.to_int64())
  }
  let due : @core.TodoDue = {
    date: state.date_value,
    time: state.time_value,
    zone: state.due_zone,
    epoch_seconds,
  }
  if due.valid() {
    Some(due)
  } else {
    None
  }
}

///|
fn open_todo_due(
  editor : @browser.Editor,
  state : Chrome,
  snapshot : @core.Snapshot,
  block : String,
  trigger : InlineTarget?,
) -> (Chrome, @rabbita.Cmd) {
  guard snapshot.document.block(block) is Some(Text(_, kind, _)) &&
    kind.is_todo() else {
    return ({ ..state, surface: Closed, }, editor.focus)
  }
  let existing = kind.todo_due()
  let zone = match existing {
    Some(due) => due.zone
    None => calendar_zone()
  }
  (
    {
      ..state,
      surface: TodoDueEditor(block, trigger),
      date_value: existing
      .map(due => due.date)
      .unwrap_or_else(() => wall_date(calendar_now(), zone)),
      time_value: existing.map(due => due.time).unwrap_or(""),
      due_zone: zone,
      invalid: false,
    },
    focus_inline_form(editor.id),
  )
}

///|
pub fn todo_due_badge(
  language : @rabbita.Val[String],
) -> @rabbita.Val[@browser.TodoDueRenderer] {
  let (now, _) = @rabbita.create_state_with_init(
    init=_ => (calendar_now(), @rabbita.none),
    update=(_, _ : Unit, _) => (calendar_now(), @rabbita.none),
    subscriptions=(_, emit) => @sub.every(15000, emit(())),
  )
  language.map2(now, (language, now) => {
    identity: (language, now),
    render: (id, due, checked, disabled) => {
      let now = calendar_now()
      let overdue = !checked &&
        (match due.epoch_seconds {
          Some(epoch) => now >= epoch.to_double() * 1000.0
          None => wall_date(now, due.zone) > due.date
        })
      let date = due.text()
      let badge = @html.Attrs::build()
        .contenteditable("false")
        .data_set("todo-due", id)
        .data_set("overdue", overdue.to_string())
        .data_set("tooltip", date + " (" + due.zone + ")")
      let text = @html.fragment([
        glyph("calendar"),
        @html.text(date),
        if overdue {
          @html.span(
            class="blocks-todo-overdue",
            @i18n.text(language, "editor.todoOverdue"),
          )
        } else {
          @html.nothing
        },
      ])
      if disabled {
        @html.span(class="blocks-todo-due", attrs=badge, text)
      } else {
        @html.button(
          type_="button",
          class="blocks-todo-due",
          attrs=badge.aria_haspopup("dialog"),
          text,
        )
      }
    },
  })
}
