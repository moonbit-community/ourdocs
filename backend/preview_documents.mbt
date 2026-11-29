///|
/// Preview content follows the work each document describes. Migration tests
/// keep the legacy seed; the application seeder imports these canonical trees.
fn preview_document(
  id : String,
  paragraphs : Array[String],
  image~ : AttachmentImage? = None,
) -> @core.Document {
  fn text(key : String, kind : @core.TextKind, value : String) -> @core.Block {
    @core.Text(
      id + "-" + key,
      kind,
      if kind.is_atomic() {
        []
      } else {
        [{ text: value, marks: [], }]
      },
    )
  }
  fn paragraph(key : String, value : String) -> @core.Block {
    text(key, Paragraph, value)
  }
  fn heading(key : String, value : String) -> @core.Block {
    text(key, Heading(2), value)
  }
  fn bullet(key : String, value : String) -> @core.Block {
    text(key, BulletedList, value)
  }
  let blocks : Array[@core.Block] = match id {
    "welcome" =>
      [
        @core.Text("welcome-p0", Paragraph, [
          { text: "Welcome to Product & Design. ", marks: [Bold], },
          {
            text: "This is our shared workspace: a home for early ideas, ongoing conversations, and the decisions we make together.",
            marks: [],
          },
        ]),
        paragraph(
          "p1", "Start with a question, give it some context, and leave a clear next step. In a blank block, type / to insert a heading, table, image, or code block. Select text to format it or leave a comment.",
        ),
        paragraph(
          "p2", "Open Product direction for a release plan and review table. In Design principles, use the outline to jump between sections. Team notes has a checklist, an @mention, and a discussion you can reply to.",
        ),
        paragraph(
          "p3", "Open Team notes as Alice and Charlie in separate browser profiles to write together. The presence indicator shows who is here, and the save indicator shows when your edits have reached the server.",
        ),
        paragraph("p4", paragraphs[4]),
        paragraph(
          "p5", "💡 Use the document menu to export Markdown, then try importing it as a new document from the space menu. Use Share to give a teammate access and choose what they can do.",
        ),
      ]
    "product-notes" =>
      [
        paragraph(
          "intro", "Ourdocs gives a team one place to think in writing. The first milestone is a dependable path from an early idea to a decision that someone else can find and act on.",
        ),
        heading("outcome", "The outcome we want"),
        @core.Quote(id + "-north-star", [
          paragraph(
            "north-star-text", "Someone who missed the conversation should still understand what we decided, why it matters, and what happens next.",
          ),
        ]),
        heading("scope", "What belongs in this milestone"),
        bullet(
          "find", "Find the right space and document without needing a direct link.",
        ),
        bullet("write", "Write and reorganize ideas without losing the thread."),
        text(
          "structure",
          NestedList(false, 1),
          "Use lists for steps, quotes for another voice, and code when exact syntax matters.",
        ),
        text(
          "shared",
          NestedList(false, 1),
          "Work together while each writer keeps their own cursor and undo history.",
        ),
        bullet(
          "return", "Come back to a saved document and continue where the work left off.",
        ),
        heading("review", "How we will review it"),
        text(
          "review-one",
          NumberedList,
          "Ask a teammate to find the latest product decision from the workspace.",
        ),
        text(
          "review-two",
          NumberedList,
          "Write a short follow-up together, then refresh and check that it is still there.",
        ),
        text(
          "review-three",
          NumberedList,
          "Record any moment where the interface made the next step unclear.",
        ),
        heading("readiness", "Release readiness"),
        bullet("review-board", "Keep the review matrix with this release item."),
        @core.Quote(@core.list_content_id(id + "-review-board"), [
          paragraph(
            "review-board-note", "Select a row or column to update the plan. Use the grip beside the selectors to move the whole table.",
          ),
          preview_review_table(),
        ]),
        text("divider", Divider, ""),
        @core.Text(id + "-open-question", Paragraph, [
          { text: "Open question: ", marks: [Bold], },
          {
            text: "How do we make the next useful action obvious without filling the document with controls?",
            marks: [Background(LightYellow)],
          },
        ]),
      ]
    "design-principles" =>
      [
        paragraph(
          "intro", "The interface helps people find their content, then gives it room. These principles guide the small decisions as much as the visible features.",
        ),
        heading("clarity", "Make the next step clear"),
        @core.Text(id + "-clarity-text", Paragraph, [
          {
            text: "Every control should lead to a clear result. ",
            marks: [Bold],
          },
          {
            text: "Use familiar words, keep related actions together, and let the document remain the focus.",
            marks: [],
          },
        ]),
        bullet(
          "navigation", "Navigation tells people where they are and how to get back.",
        ),
        bullet(
          "editing", "Editing controls appear near the work that needs them.",
        ),
        bullet(
          "feedback", "Feedback explains what changed, including when something did not save.",
        ),
        text("navigation-review", Heading(3), "Review the path back"),
        paragraph(
          "navigation-example", "Start in a document you received through Share. Check that you can get back to your main space and find the same document again under Shared with me.",
        ),
        heading("rhythm", "Give writing a comfortable rhythm"),
        paragraph(
          "rhythm-text", "A short paragraph can carry an idea. A list makes related points easier to scan. Headings mark a change of subject instead of decorating every sentence.",
        ),
        @core.Quote(id + "-reading-note", [
          paragraph(
            "quote-text", "When reviewing a draft, read it as someone arriving for the first time.",
          ),
          text("quote-check", NumberedList, "Can I see the main point?"),
          text("quote-next", NumberedList, "Do I know what to do next?"),
        ]),
        text("reading-pass", Heading(3), "Do a reading pass"),
        text("reading-on-mobile", Heading(4), "Narrow screens"),
        @core.Text(id + "-reading-example", Paragraph, [
          { text: "Read the opening at a narrow width.", marks: [Italic], },
          {
            text: " Open the outline and jump to the next section. The title and first sentence should still tell you where you landed.",
            marks: [],
          },
        ]),
        ..if image is Some(asset) {
          [
            paragraph(
              "review-flow-intro", "Use this review flow when someone picks up a draft they have not read before.",
            ),
            text(
              "review-flow",
              Image(
                @core.ImageAttributes::new(
                  asset.attachment_id,
                  "Review flow: find the decision, ask in context, then record the next step.",
                  dimensions={ width: asset.width, height: asset.height, },
                ),
              ),
              "",
            ),
          ]
        } else {
          []
        },
        heading("color", "Use emphasis with a purpose"),
        @core.Text(id + "-color-text", Paragraph, [
          { text: "Blue identifies actions. ", marks: [Foreground(Blue)], },
          {
            text: "A highlight marks a point to revisit. ",
            marks: [Background(LightYellow)],
          },
          { text: "Keep the rest quiet enough to read.", marks: [], },
        ]),
        @core.Text(id + "-reference", Paragraph, [
          { text: "For a useful review checklist, see ", marks: [], },
          {
            text: "Writing for Web Accessibility",
            marks: [Link("https://www.w3.org/WAI/tips/writing/")],
          },
          {
            text: ". Clear structure and meaningful link text help everyone.",
            marks: [],
          },
        ]),
      ]
    "weekly-notes" =>
      [
        paragraph(
          "intro", "A short record of this week's product conversation. The aim is to leave shared context, a decision, and a small set of next steps.",
        ),
        heading("heard", "What we heard"),
        bullet(
          "feedback-one", "People want to find a decision without reading every discussion that led to it.",
        ),
        bullet(
          "feedback-two", "A draft is easier to review when the question and the proposed next step are close together.",
        ),
        @core.Quote(id + "-feedback", [
          paragraph(
            "feedback-text", "I do not need a perfect document. I need enough context to make the next decision.",
          ),
        ]),
        heading("decision", "Decision"),
        @core.Text(id + "-decision-text", Paragraph, [
          {
            text: "Keep the first release focused on dependable shared writing.",
            marks: [Bold, Underline],
          },
          {
            text: " Improve the everyday details before adding another way to organize the same information.",
            marks: [],
          },
        ]),
        heading("next", "Next steps"),
        text(
          "next-one",
          Todo(true, 0),
          "Alice shortened the product brief and made the open question explicit.",
        ),
        @core.Text(
          id + "-next-two",
          ScheduledTodo(false, 0, {
            date: "2027-03-19",
            time: "",
            zone: "America/Los_Angeles",
            epoch_seconds: None,
          }),
          [
            {
              text: "@Charlie Zhou",
              marks: [
                Mention({
                  id: "35efb9b4f4e642aa9d1f9ecec60f4674",
                  user_id: "charlie",
                  name: "Charlie Zhou",
                }),
              ],
            },
            {
              text: " Review the reading and editing flows with a fresh document.",
              marks: [],
            },
          ],
        ),
        text(
          "next-detail",
          Todo(false, 1),
          "Check the outline and try an anchored comment on the decision.",
        ),
        text(
          "next-three",
          Todo(false, 0),
          "Compare notes at the next check-in and agree on the smallest useful follow-up.",
        ),
        text("divider", Divider, ""),
        paragraph(
          "parking", "Parking lot: better ways to surface decisions across documents. Keep examples here as we encounter them; no decision yet.",
        ),
        paragraph("close", "Thanks for the thoughtful feedback this week. 🙌"),
      ]
    "architecture" =>
      [
        paragraph(
          "intro", "Ourdocs keeps document behavior in MoonBit. The frontend uses Rabbita on the JavaScript target; the server uses MoonBack on the native target, with moondb at the database boundary.",
        ),
        heading("boundaries", "Keep the boundaries clear"),
        bullet(
          "model", "The editor core owns the document tree, selection, and editing commands.",
        ),
        text(
          "stable",
          NestedList(false, 1),
          "Stable block identities survive moves; shared text is not copied to reorder a document.",
        ),
        text(
          "history",
          NestedList(false, 1),
          "Each writer keeps local selection and undo history while document changes merge through CRDT operations.",
        ),
        bullet(
          "browser", "Browser interop handles input, selection geometry, clipboard, and pointer coordinates.",
        ),
        bullet(
          "server", "Backend space and document queries enforce membership before content is read or changed.",
        ),
        heading("local", "Run a local preview"),
        text(
          "commands",
          @core.code_kind("bash", "preview.sh"),
          "npm ci\nnpm run preview",
        ),
        @core.Text(id + "-reset-note", Paragraph, [
          { text: "Restarting keeps your local data. Use ", marks: [], },
          { text: "npm run preview -- --reset", marks: [Code], },
          {
            text: " only when you want to replace it with the sample workspace.",
            marks: [],
          },
        ]),
        heading("example", "A small shared-language example"),
        text(
          "moonbit",
          @core.code_kind("moonbit", "next_step.mbt", display={
            word_wrap: true,
            line_numbers: true,
            bracket_matching: true,
          }),
          "fn next_step(owner : String, task : String) -> String {\n  \"\\{owner}: \\{task}\"\n}\n\nfn main {\n  println(next_step(\"Alice\", \"Review the product brief\"))\n}",
        ),
        paragraph(
          "example-note", "Keep exact syntax in a code block so a teammate can copy it without the surrounding prose. Choose the language that matches the source.",
        ),
        @core.Quote(id + "-persistence", [
          paragraph(
            "persistence-text", "An edit is useful only if it survives the next refresh. Treat saving, recovery, and reconnecting as part of the writing experience.",
          ),
        ]),
        heading("review", "Before sharing a change"),
        text(
          "review-commands",
          CodeBlock("bash"),
          "moon fmt\nmoon check\nmoon test",
        ),
        paragraph(
          "review-note", "Add checks around the behavior that changed, review the result in a real document, and keep unrelated work in separate commits.",
        ),
      ]
    _ => paragraphs.mapi((index, value) => paragraph("p\{index}", value))
  }
  { blocks, }
}

///|
fn preview_review_table() -> @core.Block {
  let id = "product-notes-review-table"
  let rows = ["check", "read", "write", "reopen", "handoff"]
  let columns : Array[@core.TableColumn] = [
    { id: "workflow", width: 140, },
    { id: "status", width: 105, },
    { id: "evidence", width: 210, },
  ]
  let values = [
    ["Workflow", "Status", "Evidence"],
    [
      "Find a decision", "Ready", "Navigate from the space to a section using the outline.",
    ],
    [
      "Edit together", "In review", "Alice and Charlie can edit independently and see each other's cursor.",
    ],
    [
      "Reopen a draft", "Ready", "Refresh the page and confirm the saved edit is still there.",
    ],
    ["Bring one open question to the next review.", "", ""],
  ]
  let cells = Map([])
  for row_index, row in rows {
    for column_index, column in columns {
      if row != "handoff" || column_index == 0 {
        let cell = @core.table_cell_id(id, row, column.id)
        cells[cell] = [
          @core.Block::paragraph(cell + "|p", values[row_index][column_index]),
        ]
      }
    }
  }
  @core.Table(id, {
    rows,
    columns,
    cells,
    header_row: true,
    header_column: true,
    fill_column: Some("evidence"),
    alignment: Center,
    cell_styles: Map::from_array(
      ["check", "read", "write", "reopen"].map(row => {
        (
          @core.table_cell_id(id, row, "status"),
          @core.CellStyle::{ horizontal: Center, vertical: Middle, },
        )
      }),
    ),
    row_heights: Map([]),
    merges: [{ rows: ["handoff"], columns: columns.map(column => column.id), }],
  })
}

///|
/// Seed history inside the same transaction as its referenced document.
fn Store::seed_preview_discussion(
  self : Store,
  session : @collab.Session,
) -> Unit raise {
  let document = session.view().snapshot.document
  let decision = document.block_leaves("weekly-notes-decision-text")[0]
  let start = decision.start
  let end = start + decision.runs[0].text.length()
  let (anchor, focus) = session.selection_range_anchors(start~, end~)
  let thread = "cc756965587d4f4ab4c6b73001fbfa4b"
  let reply = "34c44725f74042218f845ab5fbe76bf3"
  self.insert_comment_thread(
    thread,
    "weekly-notes",
    @base64.encode(anchor[:]),
    @base64.encode(focus[:]),
    decision.runs[0].text,
    1,
  )
  self.insert_comment_message(
    thread, thread, "charlie", thread, "Can we make an edit offline and check that it returns after reconnecting?",
  )
  self.insert_comment_message(
    reply, thread, "alice", reply, "Yes. Let's make that part of the review before we call the writing flow ready.",
  )
}
