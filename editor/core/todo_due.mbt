///|
/// Date-only deadlines are inclusive in zone. Timed deadlines retain a fixed
/// instant as well as the wall time originally chosen by the writer.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct TodoDue {
  date : String
  time : String
  zone : String
  epoch_seconds : Int64?
}

///|
pub fn TextKind::is_todo(self : TextKind) -> Bool {
  self is Todo(_, _) || self is ScheduledTodo(_, _, _)
}

///|
pub fn TextKind::todo_checked(self : TextKind) -> Bool {
  self is Todo(true, _) || self is ScheduledTodo(true, _, _)
}

///|
pub fn TextKind::todo_due(self : TextKind) -> TodoDue? {
  match self {
    ScheduledTodo(_, _, due) => Some(due)
    _ => None
  }
}

///|
pub fn todo_kind(checked : Bool, depth : Int32, due : TodoDue?) -> TextKind {
  match due {
    Some(value) => ScheduledTodo(checked, depth, value)
    None => Todo(checked, depth)
  }
}

///|
fn calendar_number(text : StringView) -> Int32 {
  let mut value = 0
  for char in text {
    if char < '0' || char > '9' {
      return -1
    }
    value = value * 10 + char.to_int() - '0'.to_int()
  }
  value
}

///|
pub fn TodoDue::valid(self : TodoDue) -> Bool {
  let date = self.date
  guard date.length() == 10 && date[4:5] == "-" && date[7:8] == "-" else {
    return false
  }
  let year = calendar_number(date[:4])
  let month = calendar_number(date[5:7])
  let day = calendar_number(date[8:])
  guard year > 0 && month >= 1 && month <= 12 && day > 0 else { return false }
  let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
  let days = [
    31,
    if leap {
      29
    } else {
      28
    },
    31,
    30,
    31,
    30,
    31,
    31,
    30,
    31,
    30,
    31,
  ]
  if day > days[month - 1] ||
    self.zone.is_empty() ||
    self.zone.length() > 100 ||
    !self.zone
    .iter()
    .all(char => {
      (char >= 'a' && char <= 'z') ||
      (char >= 'A' && char <= 'Z') ||
      (char >= '0' && char <= '9') ||
      "_-/+".contains_char(char)
    }) {
    return false
  }
  if self.time.is_empty() {
    return self.epoch_seconds is None
  }
  guard self.time.length() == 5 &&
    self.time[2:3] == ":" &&
    self.epoch_seconds is Some(epoch) &&
    epoch >= -62135683200L &&
    epoch < 253402387200L else {
    return false
  }
  let hour = calendar_number(self.time[:2])
  let minute = calendar_number(self.time[3:])
  hour >= 0 && hour < 24 && minute >= 0 && minute < 60
}

///|
pub fn TodoDue::text(self : TodoDue) -> String {
  if self.time.is_empty() {
    self.date
  } else {
    self.date + " " + self.time
  }
}
