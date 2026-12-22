///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum TextKind {
  Paragraph
  Heading(Int32)
  BulletedList
  NumberedList
  NestedList(Bool, Int32)
  Todo(Bool, Int32)
  ScheduledTodo(Bool, Int32, TodoDue)
  CodeBlock(String)
  NamedCodeBlock(String, String)
  CodeBlockWithHeight(String, String, CodeHeight)
  CodeBlockWithDisplay(String, String, CodeHeight, CodeDisplay)
  Divider
  Image(ImageAttributes)
  MathBlock(String)
  Attachment(AttachmentAttributes)
}

///|
pub fn TextKind::is_list(self : TextKind) -> Bool {
  self is BulletedList ||
  self is NumberedList ||
  self is NestedList(_, _) ||
  self.is_todo()
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Mark {
  Bold
  Italic
  Underline
  Strikethrough
  Foreground(TextColor)
  Background(BackgroundColor)
  Code
  Math(String)
  Link(String)
  Mention(Mention)
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Run {
  text : String
  marks : Array[Mark]
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Block {
  Text(String, TextKind, Array[Run])
  Quote(String, Array[Block])
  Table(String, TableData)
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Document {
  blocks : Array[Block]
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Point {
  block : String
  offset : Int32
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Selection {
  anchor : Point
  focus : Point
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Snapshot {
  document : Document
  selection : Selection
  marks : Array[Mark]
}

///|
/// A versioned clipboard slice, independent of shared identities and history.
/// Open edges join surrounding text; closed edges retain block boundaries.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Fragment {
  version : Int32
  blocks : Array[Block]
  open_start : Bool
  open_end : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct Leaf {
  id : String
  kind : TextKind
  runs : Array[Run]
  start : Int32
  text : String
}

///|
#derive(Eq, Debug)
pub(all) struct RichPart {
  runs : Array[Run]
  marker : (String, TextKind, Array[String])?
}

///|
/// Storage-neutral mutations emitted by the command planner. UTF-16 points
/// refer to the document at the start of this transaction.
#derive(Eq, Debug)
pub(all) enum Operation {
  ReplaceRange(Point, Point, String, Array[Mark], Array[String])
  ReplaceParts(Point, Point, Array[String], Array[Mark], Array[String])
  ReplaceRichParts(Point, Point, Array[RichPart])
  SetBlockKind(String, TextKind)
  SetImageAlignment(String, ImageAlignment)
  SetImageHiDpi(String, Bool)
  SetCodeFilename(String, String)
  SetCodeHeightLimit(String, Bool)
  SetCodeHeight(String, Int32?)
  SetCodeWordWrap(String, Bool)
  SetCodeLineNumbers(String, Bool)
  SetCodeBracketMatching(String, Bool)
  SetListDepth(String, Int32)
  SetTodoChecked(String, Bool)
  SetTodoDue(String, TodoDue?)
  FormatRange(Point, Point, Mark, Bool)
  SetQuotePath(String, Array[String])
  RemoveTextBlock(String)
  DuplicateTextBlock(String, String)
  InsertTextBlock(String, String, TextKind, Bool)
  AppendRootParagraph(String, String)
  MoveTextBlock(String, String, Bool)
  MoveListSubtree(Array[String], String, Bool)
  MoveContainerBlock(String, Array[String], String, Bool, Array[String])
  MoveSectionBlocks(Array[String], Array[String], String, Bool, Array[String])
  EditTable(String, TableEdit)
}

///|
/// Caret positions at an empty inline code element share one text offset.
#derive(Eq, Debug)
pub(all) enum EmptyInlineCodeSide {
  Before
  Inside
  After
  Selected
}

///|
#derive(Eq)
pub struct EmptyInlineCode {
  point : Point
  marks : Array[Mark]
}

///|
/// A short-lived editing projection, not an independent persistence authority.
/// The storage adapter commits `operations` and supplies the next projection.
#derive(Eq)
pub struct State {
  current : Snapshot
  operations : Array[Operation]
  composing : Bool
  next_id : Int32
  prefix : String
  read_only : Bool
  selected_empty_code : String?
  empty_inline_codes : Array[EmptyInlineCode]
  empty_inline_code_side : EmptyInlineCodeSide?
}

///|
#derive(Eq, Debug)
pub(all) enum Command {
  Select(Int32, Int32)
  // The second argument selects the inside or outside of an inline-code edge.
  SelectInlineCodeBoundary(Int32, Bool)
  SelectEmptyInlineCode(Int32, EmptyInlineCodeSide)
  SelectEmptyCode
  Replace(Int32, Int32, String)
  InsertInlineMath(Int32, Int32, String)
  ReplaceInlineMath(Int32, Int32, String)
  MoveText(Int32, Int32, Int32)
  InputText(Int32, Int32, String)
  InsertMention(Int32, Int32, Mention)
  InsertInline(Int32, Int32, String, Mark)
  Insert(String)
  PasteFragment(Fragment)
  PasteText(String)
  PastePlainText(String)
  Backspace
  DeleteForward
  DeleteWithMermaidPreview(String, Bool)
  SetKind(TextKind)
  RenameCodeBlock(String, String)
  ToggleCodeHeightLimit(String)
  ResizeCodeBlock(String, Int32?)
  ToggleCodeWordWrap(String)
  ToggleCodeLineNumbers(String)
  ToggleCodeBracketMatching(String)
  SetTodoChecked(String, Bool)
  SetTodoDue(String, TodoDue?)
  InsertDivider
  InsertMathBlock(String)
  SetMathBlock(String, String)
  InsertBlock(BlockInsertion)
  InsertImage(ImageAttributes)
  SetImageAlignment(String, ImageAlignment)
  ToggleImageHiDpi(String)
  EnsureTrailingParagraph
  IndentList
  OutdentList
  IndentCode(Bool)
  ExitCode
  ToggleMark(Mark)
  SetForeground(TextColor?)
  SetBackground(BackgroundColor?)
  RemoveLink
  ToggleQuote
  UnwrapContainer(String)
  DeleteBlock(String)
  DuplicateBlock(String)
  MoveBlock(String, String, Bool)
  MoveBlockTo(String, BlockDestination)
  MoveHeadingSectionTo(String, BlockDestination)
  InsertTable(String, Bool)
  TableAction(String, TableEdit)
  ClearTableCells(String, Array[String], Array[String])
  FillTableCells(String, String, String, Array[String], Array[String])
  PasteTableCells(String, Array[String], Array[String], Fragment)
  FormatTableCells(String, Array[String], Array[String], Mark, Bool)
  NavigateTable(Bool)
  SubmitTableCell
  ModifiedEnter
  Undo
  Redo
  BeginComposition
  EndComposition
  SetReadOnly(Bool)
}

///|
pub fn Document::empty() -> Document {
  { blocks: [Text("b0", Paragraph, [])], }
}

///|
pub fn Block::paragraph(id : String, text : String) -> Block {
  Text(id, Paragraph, if text.is_empty() { [] } else { [{ text, marks: [], }] })
}

///|
pub fn State::snapshot(self : State) -> Snapshot {
  {
    ..self.current,
    document: self.current.document.copy(),
    marks: self.current.marks.copy(),
  }
}

///|
pub fn State::operations(self : State) -> Array[Operation] {
  self.operations.copy()
}

///|
pub fn State::is_read_only(self : State) -> Bool {
  self.read_only
}

///|
pub fn State::is_composing(self : State) -> Bool {
  self.composing
}

///|
pub fn State::selected_empty_code(self : State) -> String? {
  self.selected_empty_code
}

///|
pub fn State::empty_inline_code_points(self : State) -> Array[Point] {
  self.empty_inline_codes.map(code => code.point)
}

///|
pub fn State::empty_inline_code_side(self : State) -> EmptyInlineCodeSide? {
  self.empty_inline_code_side
}

///|
/// Focus loss and history navigation clear temporary code selections.
pub fn State::end_input_sequence(self : State) -> State {
  {
    ..self,
    selected_empty_code: None,
    empty_inline_code_side: if self.empty_inline_code_side is Some(Selected) {
      Some(Inside)
    } else {
      self.empty_inline_code_side
    },
  }
}

///|
/// Refresh from the committed store. Anchors recover selection after imports.
/// Empty code points, when supplied, are resolved in the order returned by
/// `empty_inline_code_points()`.
pub fn State::refresh(
  self : State,
  document : Document,
  selection : Selection,
  empty_inline_code_points? : Array[Point?],
) -> State {
  let selection = snap_selection(document, selection, whole_code=true)
  let empty_inline_codes = match empty_inline_code_points {
    None => self.empty_inline_codes
    Some(points) =>
      self.empty_inline_codes
      .mapi((index, code) => {
        points
        .get(index)
        .bind(point => point)
        .filter(point => {
          point.block == code.point.block &&
          // An undo or incoming edit can restore actual code at this position.
          !(touches_inline_code(document, point) &&
          !touches_inline_code(self.current.document, code.point))
        })
        .map(point => { ..code, point, })
      })
      .filter_map(code => code)
  }
  let refreshed = {
    ..self,
    current: { ..self.current, document, selection, },
    operations: [],
    empty_inline_codes,
    selected_empty_code: self.selected_empty_code.filter(id => {
      selection.anchor == selection.focus &&
      selection.focus == { block: id, offset: 0, } &&
      document.block(id) is Some(Text(_, kind, runs)) &&
      kind.is_code() &&
      runs.all(run => run.text.is_empty())
    }),
  }
  let refreshed = refreshed.reconcile_empty_inline_codes()
  if empty_inline_code_points is Some(_) &&
    refreshed.empty_inline_code_side is Some(side) {
    refreshed.select_empty_inline_code(side)
  } else {
    refreshed
  }
}

///|
fn touches_inline_code(document : Document, point : Point) -> Bool {
  marks_at(document, point, after=false).contains(Code) ||
  marks_at(document, point, after=true).contains(Code)
}

///|
pub extend Operation with Eq::{equal, not_equal}

///|
pub extend Operation with @debug.Debug::{to_repr}

///|
pub extend TextKind with Eq::{equal, not_equal}

///|
pub extend Mark with Eq::{equal, not_equal}

///|
pub extend Run with Eq::{equal, not_equal}

///|
pub extend Block with Eq::{equal, not_equal}

///|
pub extend Document with Eq::{equal, not_equal}

///|
pub extend Point with Eq::{equal, not_equal}

///|
pub extend Selection with Eq::{equal, not_equal}

///|
pub extend Snapshot with Eq::{equal, not_equal}

///|
pub extend Leaf with Eq::{equal, not_equal}

///|
pub extend State with Eq::{equal, not_equal}

///|
pub extend Command with Eq::{equal, not_equal}

///|
pub extend TextKind with ToJson::{to_json}

///|
pub extend TextKind with @json.FromJson::{from_json}

///|
pub extend Mark with ToJson::{to_json}

///|
pub extend Mark with @json.FromJson::{from_json}

///|
pub extend Run with ToJson::{to_json}

///|
pub extend Run with @json.FromJson::{from_json}

///|
pub extend Block with ToJson::{to_json}

///|
pub extend Block with @json.FromJson::{from_json}

///|
pub extend Document with ToJson::{to_json}

///|
pub extend Document with @json.FromJson::{from_json}

///|
pub extend Point with ToJson::{to_json}

///|
pub extend Point with @json.FromJson::{from_json}

///|
pub extend Selection with ToJson::{to_json}

///|
pub extend Selection with @json.FromJson::{from_json}

///|
pub extend Snapshot with ToJson::{to_json}

///|
pub extend Snapshot with @json.FromJson::{from_json}

///|
pub extend TextKind with @debug.Debug::{to_repr}

///|
pub extend Mark with @debug.Debug::{to_repr}

///|
pub extend Run with @debug.Debug::{to_repr}

///|
pub extend Block with @debug.Debug::{to_repr}

///|
pub extend Document with @debug.Debug::{to_repr}

///|
pub extend Point with @debug.Debug::{to_repr}

///|
pub extend Selection with @debug.Debug::{to_repr}

///|
pub extend Snapshot with @debug.Debug::{to_repr}

///|
pub extend Leaf with @debug.Debug::{to_repr}

///|
pub extend Command with @debug.Debug::{to_repr}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum ImageAlignment {
  Left
  Center
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct ImageAttributes {
  attachment_id : String
  alt : String
  width_percent : Int32
  dimensions : ImageDimensions?
  alignment : ImageAlignment?
  hi_dpi : Bool?
}

///|
pub fn ImageAttributes::new(
  attachment_id : String,
  alt : String,
  dimensions? : ImageDimensions,
) -> ImageAttributes {
  {
    attachment_id,
    alt,
    width_percent: 100,
    dimensions,
    alignment: None,
    hi_dpi: None,
  }
}

///|
pub fn ImageAttributes::block_alignment(
  self : ImageAttributes,
) -> ImageAlignment {
  self.alignment.unwrap_or(Center)
}

///|
pub fn ImageAttributes::is_hi_dpi(self : ImageAttributes) -> Bool {
  self.hi_dpi.unwrap_or(false)
}

///|
/// Optional layout hints; attachment preparation remains the pixel authority.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct ImageDimensions {
  width : Int32
  height : Int32
}

///|
pub fn ImageDimensions::valid(self : ImageDimensions) -> Bool {
  self.width > 0 &&
  self.height > 0 &&
  self.width <= 16384 &&
  self.height <= 16384 &&
  self.width.to_int64() * self.height.to_int64() <= 16777216L
}

///|
pub fn TextKind::is_atomic(self : TextKind) -> Bool {
  self is Divider ||
  self is Image(_) ||
  self is MathBlock(_) ||
  self is Attachment(_)
}

///|
pub fn ImageAttributes::valid(self : ImageAttributes) -> Bool {
  self.attachment_id.length() == 36 &&
  self.attachment_id.has_prefix("att-") &&
  self.attachment_id[4:]
  .iter()
  .all(ch => ch.is_ascii_digit() || (ch >= 'a' && ch <= 'f')) &&
  self.alt.length() <= 1000 &&
  !self.alt.contains("\u0000") &&
  self.width_percent >= 10 &&
  self.width_percent <= 100 &&
  self.dimensions.map(size => size.valid()).unwrap_or(true)
}

///|
pub extend ImageAttributes with Eq::{equal, not_equal}

///|
pub extend ImageAttributes with ToJson::{to_json}

///|
pub extend ImageAttributes with @json.FromJson::{from_json}

///|
pub extend ImageDimensions with Eq::{equal, not_equal}

///|
pub extend ImageDimensions with @debug.Debug::{to_repr}

///|
pub extend ImageDimensions with ToJson::{to_json}

///|
pub extend ImageDimensions with @json.FromJson::{from_json}

///|
pub extend ImageAttributes with @debug.Debug::{to_repr}

///|
pub extend ImageAlignment with Eq::{equal, not_equal}

///|
pub extend ImageAlignment with ToJson::{to_json}

///|
pub extend ImageAlignment with FromJson::{from_json}

///|
pub extend ImageAlignment with @debug.Debug::{to_repr}
