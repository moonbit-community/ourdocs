///|
/// Nine levels keep the structure bounded without depending on viewport width.
pub let max_list_depth : Int32 = 8

///|
pub fn TextKind::list_depth(self : TextKind) -> Int32 {
  match self {
    NestedList(_, depth) | Todo(_, depth) | ScheduledTodo(_, depth, _) => depth
    _ => 0
  }
}

///|
pub fn TextKind::list_base(self : TextKind) -> TextKind {
  match self {
    NestedList(true, _) => NumberedList
    NestedList(false, _) => BulletedList
    Todo(checked, _) => Todo(checked, 0)
    ScheduledTodo(checked, _, due) => ScheduledTodo(checked, 0, due)
    _ => self
  }
}

///|
pub fn TextKind::with_list_depth(self : TextKind, depth : Int32) -> TextKind {
  if self.is_todo() {
    todo_kind(self.todo_checked(), depth.max(0), self.todo_due())
  } else if !self.is_list() || depth <= 0 {
    self.list_base()
  } else {
    NestedList(self.list_base() == NumberedList, depth)
  }
}

///|
/// Completion belongs to an item, while grouping belongs to the list family.
pub fn TextKind::list_family(self : TextKind) -> TextKind {
  match self {
    Todo(_, _) | ScheduledTodo(_, _, _) => Todo(false, 0)
    _ => self.list_base()
  }
}

///|
pub fn TextKind::continuation_kind(self : TextKind) -> TextKind {
  match self {
    Todo(_, depth) | ScheduledTodo(_, depth, _) => Todo(false, depth)
    _ if self.is_list() => self
    _ => Paragraph
  }
}

///|
/// Resolve missing parents and depth gaps in the read projection only. Remote
/// deletion/moves may split a list; rendering must never emit repair writes.
pub fn Document::normalize_lists(self : Document) -> Document {
  fn walk(blocks : Array[Block]) -> Array[Block] {
    let levels : Array[Int32] = []
    let children : Map[String, Block] = Map([])
    let owners = Set::from_array(
      blocks.filter_map(block => {
        if block is Text(id, kind, _) && kind.is_list() {
          Some(id)
        } else {
          None
        }
      }),
    )
    for block in blocks {
      if block is Quote(id, _) &&
        list_content_owner(id) is Some(owner) &&
        owners.contains(owner) {
        children[owner] = block
      }
    }
    let result : Array[Block] = []
    for block in blocks {
      match block {
        Text(id, kind, runs) if kind.is_list() => {
          let raw = kind.list_depth()
          while levels.last() is Some(previous) && previous >= raw {
            levels.pop() |> ignore
          }
          levels.push(raw)
          let depth = levels.length() - 1
          result.push(Text(id, kind.with_list_depth(depth), runs))
          if children.get(id) is Some(Quote(key, content)) {
            result.push(Quote(key, walk(content)))
          }
        }
        Quote(id, content) if list_content_owner(id) is Some(owner) =>
          if !owners.contains(owner) {
            levels.clear()
            result.append(walk(content))
          }
        Quote(id, children) => {
          levels.clear()
          result.push(Quote(id, walk(children)))
        }
        Table(id, data) => {
          levels.clear()
          result.push(Table(id, data.map_cells(id, walk)))
        }
        _ => {
          levels.clear()
          result.push(block)
        }
      }
    }
    result
  }
  { blocks: walk(self.blocks), }
}

///|
pub fn Document::list_subtree(self : Document, id : String) -> Array[String] {
  let scope = self.editing_scope(id)
  guard scope.search_by(block => block.id() == id) is Some(index) &&
    scope[index] is Text(_, kind, _) else {
    return []
  }
  let result = [id]
  if kind.is_list() {
    for block in scope[index + 1:] {
      match block {
        Quote(container, _) if list_content_owner(container) is Some(_) => ()
        Text(child, child_kind, _) if child_kind.is_list() &&
          child_kind.list_depth() > kind.list_depth() => result.push(child)
        _ => break
      }
    }
  }
  result
}

///|
fn Document::list_item_blocks(self : Document, id : String) -> Array[Block] {
  let owners = Set::from_array(self.list_subtree(id))
  self
  .editing_scope(id)
  .filter(block => {
    owners.contains(block.id()) ||
    (list_content_owner(block.id()) is Some(owner) && owners.contains(owner))
  })
}

///|
fn Document::previous_list_sibling(self : Document, id : String) -> Block? {
  let scope = self.editing_scope(id)
  guard scope.search_by(block => block.id() == id) is Some(index) else {
    return None
  }
  for i = index - 1; i >= 0; i = i - 1 {
    let block = scope[i]
    if list_content_owner(block.id()) is None {
      return Some(block)
    }
  }
  None
}

///|
pub fn Document::list_move_target(
  self : Document,
  id : String,
  down : Bool,
) -> String? {
  if self.block(id) is Some(Text(_, _, _)) {
    self.block_move_target(id, down)
  } else {
    None
  }
}

///|
fn indent_list(state : State, outdent : Bool) -> State {
  let doc = state.current.document
  let leaves = doc.leaves()
  let selected = selected_ids(state.current)
  let changed : Set[String] = Set([])
  for leaf in leaves {
    if selected.contains(leaf.id) && !changed.contains(leaf.id) {
      if !leaf.kind.is_list() {
        return state
      }
      let group = doc.list_subtree(leaf.id)
      if !outdent {
        guard doc.previous_list_sibling(leaf.id) is Some(Text(_, parent, _)) &&
          parent.is_list() &&
          parent.list_depth() >= leaf.kind.list_depth() else {
          return state
        }
        if leaves.any(item => {
            group.contains(item.id) && item.kind.list_depth() >= max_list_depth
          }) {
          return state
        }
      }
      for id in group {
        changed.insert(id)
      }
    }
  }
  let operations : Array[Operation] = []
  fn walk(blocks : Array[Block]) -> Array[Block] {
    blocks.map(block => {
      match block {
        Quote(id, children) => Quote(id, walk(children))
        Table(id, data) => Table(id, data.map_cells(id, walk))
        Text(id, kind, runs) if changed.contains(id) => {
          let depth = kind.list_depth()
          let next = if outdent && depth == 0 {
            Paragraph
          } else {
            kind.with_list_depth(depth + (if outdent { -1 } else { 1 }))
          }
          if next == Paragraph {
            operations.push(SetBlockKind(id, Paragraph))
          } else {
            operations.push(SetListDepth(id, next.list_depth()))
          }
          Text(id, next, runs)
        }
        _ => block
      }
    })
  }
  let document : Document = { blocks: walk(doc.blocks), }
  record(state, { ..state.current, document, }, state.next_id, operations)
}

///|
pub fn Document::can_indent_list(self : Document, id : String) -> Bool {
  let leaves = self.leaves()
  guard leaves.iter().find_first(leaf => leaf.id == id) is Some(leaf) else {
    return false
  }
  guard self.previous_list_sibling(id) is Some(Text(_, previous, _)) else {
    return false
  }
  let group = self.list_subtree(id)
  leaf.kind.is_list() &&
  previous.is_list() &&
  previous.list_depth() >= leaf.kind.list_depth() &&
  !leaves.any(item => {
    group.contains(item.id) && item.kind.list_depth() >= max_list_depth
  })
}
