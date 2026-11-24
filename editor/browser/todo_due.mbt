///|
pub(all) struct TodoDueRenderer {
  identity : (String, Double)
  render : (String, @core.TodoDue, Bool, Bool) -> @html.Html
}

///|
pub impl Eq for TodoDueRenderer with fn equal(self, other) {
  self.identity == other.identity
}

///|
fn default_todo_due_badge(
  _id : String,
  due : @core.TodoDue,
  _checked : Bool,
  _disabled : Bool,
) -> @html.Html {
  @html.span(
    class="blocks-todo-due",
    attrs=@html.Attrs::build().contenteditable("false"),
    due.text(),
  )
}
