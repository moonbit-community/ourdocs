///|
pub fn Store::seed(
  self : Store,
  rich_documents~ : Bool = false,
  preview_image? : ImportImage,
) -> Unit raise {
  self.seed_with_password_hasher(password_hash, rich_documents~, preview_image?)
}

///|
pub fn Store::needs_seed(self : Store) -> Bool raise {
  self.db.query("SELECT id FROM users LIMIT 1", []).is_empty()
}

///|
fn Store::seed_with_password_hasher(
  self : Store,
  hash_password : (String) -> String raise,
  rich_documents~ : Bool,
  preview_image? : ImportImage,
) -> Unit raise {
  // Import only into an empty database. Never reset passwords on a restart.
  guard self.needs_seed() else { return }
  let alice_hash = hash_password("Ourdocs123!")
  let bob_hash = hash_password("Ourdocs123!")
  let charlie_hash = hash_password("Ourdocs123!")
  self.db.begin()
  errdefer self.db.rollback()
  self.db.execute("INSERT INTO spaces VALUES (?, ?, ?)", [
    Text("product"),
    Text("Product & Design"),
    Text("A home for our ideas, decisions, and shared knowledge."),
  ])
  |> ignore
  self.db.execute("INSERT INTO spaces VALUES (?, ?, ?)", [
    Text("engineering"),
    Text("Engineering"),
    Text("Build thoughtfully. Record decisions. Move forward together."),
  ])
  |> ignore
  for
    (id, name, display, hash, space) in [
      ("alice", "alice", "Alice Lin", alice_hash, "product"),
      ("bob", "bob", "Bob Chen", bob_hash, "engineering"),
      ("charlie", "charlie", "Charlie Zhou", charlie_hash, "product"),
    ] {
    self.db.execute("INSERT INTO users VALUES (?, ?, ?, ?, ?)", [
      Text(id),
      Text(name),
      Text(display),
      Text(hash),
      Text(space),
    ])
    |> ignore
    self.db.execute("INSERT INTO space_members VALUES (?, ?)", [
      Text(space),
      Text(id),
    ])
    |> ignore
  }
  for
    (id, title, summary, paragraphs) in [
      (
        "welcome",
        "Welcome to our shared space",
        "Start here for the ideas and decisions that bring us together.",
        [
          "Welcome to Product & Design. This is our shared workspace: a home for early ideas, ongoing conversations, and the decisions we make together.",
          "A useful document is a starting point. It helps us frame a problem before we begin, capture our thinking along the way, and keep what we learn when the work is done.",
          "This space includes sample notes on product direction, design principles, and our weekly conversation. Return to your workspace to browse all documents and find a place to start.",
          "Every paragraph has a place of its own. As our documents grow, these small pieces of writing will carry more conversations and connect our shared knowledge.",
          "You are exploring a shared preview. All accounts and documents are sample data. Changes save automatically, and people in the same space can work on a document together.",
          "Here is to giving good ideas somewhere to grow.",
        ],
      ),
      (
        "product-notes",
        "Product direction and our first milestone",
        "A clear first step: make finding and reading documents feel effortless.",
        [
          "Ourdocs begins with an everyday team need: sign in, find your space, and read the documents that belong to your team in a calm, focused environment.",
          "The first milestone establishes the relationship between people, shared spaces, and documents. Members can read documents in their space; a direct link does not grant access to someone outside it.",
          "Documents bring together prose, lists, quotes, code, and images. Each block keeps its identity as people edit and reorganize their work.",
          "Success means the complete path from signing in to reading a document works reliably.",
        ],
      ),
      (
        "design-principles",
        "Design principles: let the content lead",
        "Clear navigation, comfortable reading, and just enough interface.",
        [
          "The interface helps people find their content, then gives it room. Consistent space navigation provides orientation; a clear hierarchy of titles and paragraphs supports reading.",
          "Color communicates state. Blue marks actions and the current location, quieter tones organize supporting details, and body text stays easy to read.",
          "Every control should lead to a clear result. We introduce new actions when they are ready to use.",
        ],
      ),
      (
        "weekly-notes",
        "Team notes · from agreement to action",
        "This week’s conversation and the next step, in one place.",
        [
          "This week we followed the complete writing journey: find a document, shape an idea, and leave a clear next step for the team.",
          "Preview data should feel realistic and be easy to verify. Two isolated spaces let different accounts enter their own main space and exercise the access rules.",
          "Next, we will gather feedback on reading: are documents easy to find, is the content clear, and can people find their way back when something goes wrong?",
        ],
      ),
    ] {
    self.seed_document(
      id,
      "product",
      "alice",
      title,
      summary,
      paragraphs,
      rich_documents~,
      preview_image=if id == "design-principles" { preview_image } else { None },
    )
  }
  self.seed_document(
    "architecture",
    "engineering",
    "bob",
    "Architecture and local development",
    "System boundaries, the data model, and development conventions.",
    [
      "The frontend uses MoonBit’s JavaScript target with Rabbita. The server uses the native target with MoonBack. Database access goes through moondb, with SQLite for local preview.",
      "Space membership grants document read access. Sessions live in the database; the browser holds a random token and the server stores its digest.",
      "Document blocks keep stable identities in shared CRDT state. Local edits save automatically and merge with other writers through authenticated WebSocket connections.",
    ],
    rich_documents~,
  )
  self.ensure_demo_space_owners()
  self.initialize_document_order()
  self.db.commit()
}

///|
fn Store::seed_document(
  self : Store,
  id : String,
  space : String,
  author : String,
  title : String,
  summary : String,
  paragraphs : Array[String],
  rich_documents~ : Bool,
  preview_image~ : ImportImage? = None,
) -> Unit raise {
  self.db.execute(
    "INSERT INTO documents(id, space_id, title, summary, author_id) VALUES (?, ?, ?, ?, ?)",
    [Text(id), Text(space), Text(title), Text(summary), Text(author)],
  )
  |> ignore
  let initial = if rich_documents {
    preview_document(
      id,
      paragraphs,
      image=preview_image.map(image => image.attachment),
    )
  } else {
    @core.Document::{
      blocks: paragraphs.mapi((i, text) => {
        @core.Block::paragraph("\{id}-p\{i}", text)
      }),
    }
  }
  let leaves = initial.leaves()
  // Keep the legacy projection readable while canonical state owns structure.
  // Insert in reverse order so reading must use the explicit position.
  for i = leaves.length() - 1; i >= 0; i = i - 1 {
    self.db.execute("INSERT INTO blocks VALUES (?, ?, 'paragraph', ?, ?)", [
      Text(leaves[i].id),
      Text(id),
      Int(i),
      Text(leaves[i].text),
    ])
    |> ignore
  }
  if rich_documents {
    let session = match
      @collab.Session::new(client_id=fresh_client(), initial~) {
      Ok(session) => session
      Err(error) => fail("Invalid preview document \{id}: \{error}")
    }
    defer session.destroy()
    let schema_version = session.required_schema()
    self.activate_document_schema(schema_version)
    self.db.execute(
      "INSERT INTO document_states(document_id, state, schema_version, revision) VALUES (?, ?, ?, 1)",
      [Text(id), Blob(session.export_update()), Int(schema_version)],
    )
    |> ignore
    if id == "weekly-notes" {
      self.seed_preview_discussion(session)
    }
    if preview_image is Some(image) {
      let now = self.db.query("SELECT unixepoch()", [])[0].int64(0)
      self.publish_import_image(id, author, image, now)
    }
  }
  self.index_document_blocks(
    id,
    leaves.map(leaf => (leaf.id, leaf.text)),
    if rich_documents {
      1
    } else {
      0
    },
  )
}
