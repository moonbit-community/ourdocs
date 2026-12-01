///|
fn main {
  let blocks : Array[@core.Block] = [
    Text("stress-heading", Heading(1), [
      { text: "Long document benchmark", marks: [], },
    ]),
    @core.Block::paragraph("stress-target", "Comment target for the benchmark"),
  ]
  let token = "Review the pending requirements and record the next action."
  for index in 0..<500 {
    blocks.push(@core.Block::paragraph("stress-paragraph-\{index}", token))
  }
  let deletions = 6000
  for
    (label, fragmented, client_id) in [
      ("clean", false, 6101UL),
      ("history", true, 6102UL),
    ] {
    let initial : @core.Document = {
      blocks: [
        ..blocks,
        @core.Block::paragraph(
          "stress-history",
          if fragmented {
            ""
          } else {
            "x".repeat(deletions)
          },
        ),
      ],
    }
    let session = @collab.Session::new(client_id~, initial~).unwrap()
    defer session.destroy()
    if fragmented {
      let text = session.store.text
      let start = text.length()
      try! session.store.doc.transact(_ => {
        text.insert(start, "x ".repeat(deletions))
        for index = deletions - 1; index >= 0; index = index - 1 {
          text.remove_range(start + 2 * index + 1, 1)
        }
      })
    }
    let anchors : Array[Json] = []
    for index in 0..<120 {
      let from = initial.offset_of({
        block: "stress-paragraph-\{index}",
        offset: 0,
      })
      let (anchor, focus) = session.selection_range_anchors(
        start=from,
        end=from + 12,
      )
      anchors.push({
        "anchor": Json(@base64.encode(anchor)),
        "focus": Json(@base64.encode(focus)),
      })
    }
    println(
      Json::object({
        "name": Json(label),
        "schema": @json.ToJson::to_json(session.required_schema()),
        "state": Json(@base64.encode(session.export_update())),
        "anchors": Json::array(anchors),
      }).stringify(),
    )
  }
}
