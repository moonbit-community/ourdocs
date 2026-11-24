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
    blocks.map(block => {
      match block {
        Text(id, kind, runs) if kind.is_list() => {
          let raw = kind.list_depth()
          while levels.last() is Some(previous) && previous >= raw {
            levels.pop() |> ignore
          }
          levels.push(raw)
          let depth = levels.length() - 1
          Text(id, kind.with_list_depth(depth), runs)
        }
        Quote(id, children) => {
          levels.clear()
          Quote(id, walk(children))
        }
        Table(id, data) => {
          levels.clear()
          Table(id, data.map_cells(id, walk))
        }
        _ => {
          levels.clear()
          block
        }
      }
    })
  }
  { blocks: walk(self.blocks), }
}

///|
pub fn Document::list_subtree(self : Document, id : String) -> Array[String] {
  let leaves = self.leaves()
  let paths = self.quote_paths()
  let result = []
  let mut root : Leaf? = None
  for leaf in leaves {
    if leaf.id == id {
      root = Some(leaf)
      result.push(id)
    } else if root is Some(parent) {
      if !parent.kind.is_list() ||
        !leaf.kind.is_list() ||
        leaf.kind.list_depth() <= parent.kind.list_depth() ||
        paths[leaf.id] != paths[id] {
        break
      }
      result.push(leaf.id)
    }
  }
  result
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
  let paths = doc.quote_paths()
  let mut previous : Leaf? = None
  for leaf in leaves {
    if selected.contains(leaf.id) && !changed.contains(leaf.id) {
      if !leaf.kind.is_list() {
        return state
      }
      let group = doc.list_subtree(leaf.id)
      if !outdent {
        guard previous is Some(parent) &&
          parent.kind.is_list() &&
          parent.kind.list_depth() >= leaf.kind.list_depth() &&
          paths[parent.id] == paths[leaf.id] else {
          return state
        }
        if leaves.any(item => {
            group.contains(item.id) && item.kind.list_depth() >= max_list_depth
          }) {
          return state
        }
      }
      for id in group {
        changed.add(id)
      }
    }
    previous = Some(leaf)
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
  let index = leaves.filter(item => item.start < leaf.start).length()
  if index == 0 {
    return false
  }
  let previous = leaves[index - 1]
  let group = self.list_subtree(id)
  leaf.kind.is_list() &&
  previous.kind.is_list() &&
  previous.kind.list_depth() >= leaf.kind.list_depth() &&
  self.quote_paths()[previous.id] == self.quote_paths()[id] &&
  !leaves.any(item => {
    group.contains(item.id) && item.kind.list_depth() >= max_list_depth
  })
}

///|
/// Continuing a parent at its end must not transfer its children to the new
/// empty sibling. Insert after the complete subtree and retain its root level.
fn continue_parent_list(state : State) -> State? {
  let doc = state.current.document
  let leaves = doc.leaves()
  let focus = state.current.selection.focus
  let leaf = leaves.iter().find_first(item => item.id == focus.block).unwrap()
  let group = doc.list_subtree(leaf.id)
  if !leaf.kind.is_list() ||
    focus.offset != leaf.text.length() ||
    group.length() < 2 {
    return None
  }
  let last = leaves
    .iter()
    .find_first(item => item.id == group[group.length() - 1])
    .unwrap()
  let (id, next_id) = fresh_id(doc, state.next_id, state.prefix)
  let replacements = [
    Text(last.id, last.kind, last.runs),
    Text(id, leaf.kind.continuation_kind(), []),
  ]
  let document : Document = {
    blocks: replace_blocks(doc.blocks, last.id, Set([]), replacements),
  }
  let at : Point = { block: last.id, offset: last.text.length(), }
  let point : Point = { block: id, offset: 0, }
  Some(
    record(
      state,
      {
        ..state.current,
        document,
        selection: { anchor: point, focus: point, },
      },
      next_id,
      [
        ReplaceRange(at, at, "\n", state.current.marks.copy(), [id]),
        SetBlockKind(id, leaf.kind.continuation_kind().list_base()),
        SetListDepth(id, leaf.kind.list_depth()),
      ],
    ),
  )
}
